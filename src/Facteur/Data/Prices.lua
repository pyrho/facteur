-- Data/Prices.lua
-- What the auction house thinks an item is worth, so the judge can say "put it
-- on the AH" or "just vendor it" instead of quietly leaving it in the bags.
--
-- QM-172: TWO SOURCES. MIDAS is the price source (installed, MIT, public API
-- v1 on the global `MidasAPI`) and Auctionator is the FALLBACK. The pivot
-- (player, 2026-12-07): Facteur keeps the logistics brain and stops being a
-- market-data addon -- Auctionator's last-scanned minimum is "dumb guidance",
-- Midas's generation-cached metrics are the market's own answer.
--   * Judge's AH-vs-vendor verdict  -> MidasAPI.GetFairPrice     (kind "fair")
--   * the post price (PostPlan)     -> MidasAPI.GetFairPrice     (kind "fair")
--   * what a BUY costs right now    -> MidasAPI.GetCurrentPrice  (kind "current")
--   * the vendor-line sanity check  -> MidasAPI.GetQuickSellPrice(kind "quick")
-- Every one of them falls back to Auctionator's number, and every Midas getter
-- is nil until Midas has data (API.lua: "every getter returns nil ... handle
-- nil!"). No Midas, not ready, a throw, a 0 or a string -- all "no answer here",
-- and the fallback is asked exactly as it was before QM-172.
--
-- AUCTIONATOR (still the fallback, and the only reader before QM-172):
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
-- QM-208 (player rule 2026-12-11): "any gain above 50s goes to the AH instead of
-- the vendor". At or above this net, the 2x ratio STOPS applying -- the item only
-- has to not lose to what the vendor pays (net >= the stack's liquid value). Under
-- 50s the old 2x gate holds, and an item is never listed below the vendor's copper.
local HIGH_VALUE_NET = 5000   -- 50s in copper

-- QM-053: the three numbers are read by Logic/Judge.lua so a refusal sentence
-- speaks the SAME floor and ratio the gate used -- never a copy that drifts.
-- QM-208 adds the high-value bar to the same export (Judge prints it in /fac debug).
Prices.AH_CUT, Prices.MIN_NET, Prices.VENDOR_RATIO = AH_CUT, MIN_NET, VENDOR_RATIO
Prices.HIGH_VALUE_NET = HIGH_VALUE_NET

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

-- ------------------------------------------------------------------- Midas
-- QM-172: the market's own answer. Midas ships a public API v1 (Midas/API.lua,
-- MIT, installed beside us): everything lives on the global `MidasAPI`, prices
-- are COPPER, `item` accepts an itemID / "1529" / a link / "item:1529", and
-- EVERY getter returns nil when Midas has no data yet. So this source is
-- nil-first: no global, IsReady() false, a throw, a 0 or a string all mean "no
-- answer here" and the Auctionator fallback is asked exactly as before.
-- ONE getter per consumer, because "which number is this" is the whole point:
--   fair    GetFairPrice       the verdict price and the post price
--   current GetCurrentPrice    what buying costs NOW
--   quick   GetQuickSellPrice  the liquidation sanity check
local MIDAS_GETTERS = {
    fair = "GetFairPrice", current = "GetCurrentPrice", quick = "GetQuickSellPrice",
}

--- Wall clock in seconds, or 0 when the client will not say (an age is then
--- nil, never invented).
local function Epoch()
    local fn = rawget(_G, "time")
    if type(fn) ~= "function" then return 0 end
    local ok, t = pcall(fn)
    return (ok and type(t) == "number" and t > 0) and t or 0
end

--- The MidasAPI global, only when it says it is ready. `IsReady()` is false
--- before PLAYER_LOGIN (API.lua: `M.db ~= nil`), and asking then would answer
--- nil for every item -- which is "no price", not "no scan".
local function MidasAPI()
    local api = rawget(_G, "MidasAPI")
    if type(api) ~= "table" then return nil end
    local ready = rawget(api, "IsReady")
    if type(ready) == "function" then
        local ok, on = pcall(ready)
        if not ok or on ~= true then return nil end
    end
    return api
end

--- The item arguments to try, in order: the row's own LINK first (Auctionator
--- is asked that way, QM-107) and the bare id second. Midas resolves a suffixed
--- link to its BASE item (API.lua keyOf), so this is a key-form question, not a
--- suffix one -- both forms reach the same archive row.
local function MidasArgs(itemID, link)
    if type(link) == "string" and link ~= "" then return { link, itemID } end
    return { itemID }
end

--- ONE Midas getter's price for the item, or nil. A throw is "no price", never
--- a broken judge (the same discipline AuctionatorUnit keeps).
local function MidasUnit(api, kind, itemID, link)
    local get = rawget(api, MIDAS_GETTERS[kind] or MIDAS_GETTERS.fair)
    if type(get) ~= "function" then return nil end
    for _, arg in ipairs(MidasArgs(itemID, link)) do
        local ok, value = pcall(get, arg)
        if ok and Worth(value) then return math.floor(value + 0.5) end
    end
    return nil
end

--- `GetMarketInfo` once: the sell ODDS (the Judge's secondary signal), the
--- quick price and lastSeen (the age of the scan behind the numbers). A fresh
--- copy Midas hands out, per its API contract; nil is the normal "nothing".
local function MidasInfo(api, itemID, link)
    local get = rawget(api, "GetMarketInfo")
    if type(get) ~= "function" then return nil end
    for _, arg in ipairs(MidasArgs(itemID, link)) do
        local ok, value = pcall(get, arg)
        if ok and type(value) == "table" then return value end
    end
    return nil
end

--- The Midas answer for ONE item and one kind:
--- { unit, source = "Midas", kind, odds|nil, quick|nil, ageDays|nil } | nil.
--- `odds` is the chance one 48 h auction at the fair price sells (0..1) -- the
--- Judge's SECONDARY signal (QM-172: it never changes a verdict here).
local function MidasQuote(kind, itemID, link)
    local api = MidasAPI()
    if not api then return nil end
    local unit = MidasUnit(api, kind, itemID, link)
    if not unit then return nil end
    local out = { unit = unit, source = "Midas", kind = kind }
    local info = MidasInfo(api, itemID, link)
    if type(info) == "table" then
        if Worth(info.quick) then out.quick = math.floor(info.quick + 0.5) end
        local odds = tonumber(info.odds)
        if odds and odds == odds and odds > 0 and odds <= 1 then out.odds = odds end
        local seen, now = tonumber(info.lastSeen), Epoch()
        if seen and seen > 0 and now > seen then out.ageDays = (now - seen) / 86400 end
    end
    return out
end

--- Can Midas answer a price right now? Display only: the price path asks it per
--- call. False before PLAYER_LOGIN and with the addon absent.
function Prices.MidasReady()
    return MidasAPI() ~= nil
end

--- Midas's own version, for /fac debug: "1.3.7" or nil.
function Prices.MidasVersion()
    local api = MidasAPI()
    local fn = type(api) == "table" and rawget(api, "GetVersion") or nil
    if type(fn) ~= "function" then return nil end
    local ok, version = pcall(fn)
    return (ok and type(version) == "string") and version or nil
end

--- The odds ONE 48 h auction at `ask` sells (0..1), or nil when Midas has none.
--- `ask` omitted = the current price, per Midas's own contract; QM-172 passes the
--- fair price so the number matches the verdict line. The SECONDARY signal: the
--- Judge stores it on the row and the verdict tail may mention it, and no
--- decision rule reads it.
function Prices.Odds(itemID, link, ask)
    local api = MidasAPI()
    local get = type(api) == "table" and rawget(api, "GetSellOdds") or nil
    local id = tonumber(itemID)
    if type(get) ~= "function" or not id then return nil end
    for _, arg in ipairs(MidasArgs(id, link)) do
        local ok, value = pcall(get, arg, ask)
        if ok and type(value) == "number" and value == value and value > 0 and value <= 1 then
            return value
        end
    end
    return nil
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
-- QM-172: `kindTally` says which Midas number answered ("fair"/"current"/
-- "quick") for the items Midas priced, so the dump can name the source per line.
local tally, viaTally, kindTally = {}, {}, {}

function Prices.ResetTally()
    tally, viaTally, kindTally = {}, {}, {}
end

--- The counts behind the "auc=m none=k" part of the /fac debug line: how many
--- distinct items of the last pass each source priced, and how many nothing did.
--- QM-172: Midas answers first, so `midas` is the count it priced and `auc` is
--- what the Auctionator fallback had to cover.
function Prices.Tally()
    local midas, auc, none = 0, 0, 0
    for _, source in pairs(tally) do
        if source == "Midas" then midas = midas + 1
        elseif source == "Auctionator" then auc = auc + 1
        else none = none + 1 end
    end
    return midas, auc, none
end

--- How many Midas-priced items of the last pass answered each KIND of getter
--- (fair / current / quick) -- "who priced what" for /fac debug.
function Prices.KindTally()
    local fair, current, quick = 0, 0, 0
    for _, kind in pairs(kindTally) do
        if kind == "fair" then fair = fair + 1
        elseif kind == "current" then current = current + 1
        elseif kind == "quick" then quick = quick + 1 end
    end
    return fair, current, quick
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

--- The unit price for ONE item and where it came from, or nil when neither
--- source has one: { unit = copper, source = "Midas"|"Auctionator",
--- kind = "fair"|"current"|"quick" (Midas only), via = "link"|"id"|nil,
--- ageDays = days|nil, odds = 0..1|nil, quick = copper|nil }.
---
--- QM-172: `kind` picks WHICH market number the caller wants:
---   "fair"    (default) the verdict price, and the price a post is planned at
---   "current" what buying costs RIGHT NOW (the BUY's ceiling)
---   "quick"   what a fast sale is worth (the vendor line's sanity check)
--- Midas answers first when it is installed, ready and has that number;
--- Auctionator is the fallback for the SAME call -- it only has one number (its
--- last-scanned minimum), so every kind falls back to it unchanged.
--- QM-107: `link` is the row's own item link. On Forever a random-suffix item is
--- priced under `gr:<id>:<suffix>`, so Auctionator is asked by LINK first; the id
--- stays the fallback. `via` says which key answered, so a mismatch is visible
--- in /fac debug instead of only in a screenshot.
function Prices.Quote(itemID, link, kind)
    local id = tonumber(itemID)
    if not id then return nil end
    if kind ~= "current" and kind ~= "quick" then kind = "fair" end
    local midas = MidasQuote(kind, id, link)
    if midas then
        tally[id] = "Midas"
        kindTally[id] = kind
        viaTally[id] = nil
        return midas
    end
    local unit, age, via = AuctionatorUnit(id, link)
    if unit then
        tally[id] = "Auctionator"
        viaTally[id] = via
        kindTally[id] = nil
        return { unit = unit, source = "Auctionator", ageDays = age, via = via }
    end
    tally[id] = "none"
    viaTally[id] = nil
    kindTally[id] = nil
    return nil
end

--- Which source priced one item, or nil: "Midas" when its market answered,
--- "Auctionator" for the fallback. `link` is the row's own link (QM-107):
--- passing it keeps the answer -- and the `via` tally -- on the key the row
--- actually asked with.
function Prices.Provenance(itemID, link)
    local quote = Prices.Quote(itemID, link)
    if not quote then return nil end
    return quote.source
end

--- The source QM asks, and what it answered, for a "no price" reason:
--- " (Midas 12c)" / " (Auctionator 12c)" / " (Auctionator -)". A source that HAS
--- a price but lost the AH rule still shows its number -- the row then says why
--- it was left alone instead of pretending nothing was ever priced.
--- Reads the sources directly (never Quote): a diagnostic must not move the
--- tally it is read beside.
function Prices.TriedText(itemID, link)
    local id = tonumber(itemID)
    if not id then return nil end
    local midas = MidasQuote("fair", id, link)
    if midas then return " (Midas " .. Prices.Money(midas.unit) .. ")" end
    local unit = AuctionatorUnit(id, link)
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
--- returns worth(bool), netCopper, vendorCopper, unitCopper, source, ageDays, why,
--- quote (unit = the market price for ONE item, nil when nothing has one; the
--- verdict text shows it so a manual price check reads the same number).
--- QM-172: `source` is "Midas" or "Auctionator" and rides through to the row, so
--- the verdict never has to guess where its number came from; `quote` is the
--- whole price record (odds, quick) for the callers that want the secondary
--- signals. QM-172 DID NOT CHANGE THE DECISION RULES at the time (the same 10s
--- floor, the same 2x vendor ratio, the same three why-codes); QM-208 later
--- changed exactly one of them -- see its note on the high-value bar below.
--- QM-053: the 7th value is the WHY-CODE -- "ok" when it is worth the AH,
--- otherwise "no_quote" | "under_floor" | "under_vendor" | "thin_margin" -- so
--- the row can name the gate that refused instead of blaming a missing price it
--- plainly has.
--- D2: a trade good skips the vendor-ratio gate (Judge never vendors a
--- material, so "2x vendor" is not a comparison that can apply); MIN_NET holds.
--- QM-208: a HIGH-VALUE stack (net >= HIGH_VALUE_NET) skips the ratio too; it is
--- refused ("under_vendor") only when the AH nets less than the VENDOR pays for
--- the stack -- an item is never listed below what vendoring it would bring.
--- The quick-sell number (QM-172's yardstick) is NOT this gate's: quick-sell is a
--- liquidation estimate, not copper the player can bank today, so above the bar
--- only the vendor price counts. Below the bar quick-sell still decides.
function Prices:Compare(entry)
    local count = tonumber(entry.count) or 1
    local unitVendor = tonumber(entry.sellPrice) or 0
    local vendor = unitVendor * count
    local tradeGood = IsTradeGood(entry)

    -- QM-107: the row's own link, so a random-suffix item is priced off ITS
    -- Auctionator row (`gr:<id>:<suffix>`) and not the plain item's.
    -- QM-172: "fair" is the verdict price -- Midas's market answer, Auctionator
    -- as the fallback.
    local quote = Prices.Quote(entry.itemID, entry.link, "fair")
    if not quote then return false, nil, vendor, nil, nil, nil, "no_quote", nil end
    local unit, source, ageDays = quote.unit, quote.source, quote.ageDays

    local net = math.floor(unit * count * AH_CUT)
    if net < MIN_NET then return false, net, vendor, unit, source, ageDays, "under_floor", quote end
    -- QM-172: the sanity comparison is fed the QUICK-SELL value when Midas has
    -- one -- what the stack would really fetch fast is a better "the vendor
    -- already wins" test than the vendor's own copper, and a fair price below
    -- it means the item is a vendor item however the fair number reads. The
    -- vendor value RETURNED stays the vendor's, so "Vendor 1s 20c" still means
    -- the vendor's number; only the gate's yardstick moves.
    local liquid = unitVendor
    local liquidKind = "vendor"
    if Worth(quote.quick) and quote.quick > liquid then
        liquid, liquidKind = quote.quick, "quick"
    end
    liquid = (liquid or 0) * count
    -- the yardstick the gate actually used rides the price record, so a refusal
    -- sentence can name it instead of contradicting itself.
    quote.liquid, quote.liquidKind = liquid, liquidKind
    -- QM-208 (player rule 2026-12-11): a high-value stack does not have to beat
    -- vendoring by 2x -- it only has to not LOSE to it. The loss is measured
    -- against the VENDOR's copper for the stack (`vendor`), never `liquid`:
    -- quick-sell is what a fast sale might fetch, not a price the player can
    -- bank, so a quick value above the vendor must not send a 50s+ stack to the
    -- vendor. Below the bar the old ratio (quick-aware, QM-172) still decides.
    local highValue = net >= HIGH_VALUE_NET
    if not tradeGood and liquid > 0 then
        if highValue then
            if net < vendor then
                return false, net, vendor, unit, source, ageDays, "under_vendor", quote
            end
        elseif net < liquid * VENDOR_RATIO then
            return false, net, vendor, unit, source, ageDays, "thin_margin", quote
        end
    end
    return true, net, vendor, unit, source, ageDays, "ok", quote
end

--- The tail of an AH verdict: " (78c ea, 3h)" = the market unit price and how
--- old the scan behind it is. QM-124: Auctionator's age is in DAYS
--- (Auctionator.Database:GetPriceAge, Source/Database/Mixin.lua:183) and it is
--- only said once the price is past a week -- " (12s 34c ea, 9d old)".
--- QM-172: Midas's age is its last scan day (GetMarketInfo's lastSeen), and when
--- it has a sell ODDS the tail says so -- " (12s 34c ea, sell 62%)" -- as a
--- SECONDARY signal the player can weigh. It never changes a verdict.
--- "" when there is no unit price.
function Prices.Detail(unit, ageDays, odds)
    if type(unit) ~= "number" then return "" end
    local parts = { Prices.Money(unit) .. " ea" }
    if type(ageDays) == "number" and ageDays > AUC_STALE_DAYS then
        parts[#parts + 1] = ("%dd old"):format(math.floor(ageDays))
    end
    local pct = tonumber(odds)
    if pct and pct > 0 and pct <= 1 then
        parts[#parts + 1] = ("sell %d%%"):format(math.floor(pct * 100 + 0.5))
    end
    return " (" .. table.concat(parts, ", ") .. ")"
end

--- What /fac debug prints, without asking a price: whether each source can
--- answer (`midas`, `auctionator`), the last judged pass counted per distinct
--- item and per source (`midas`/`auc`/`none`), how many distinct items were asked
--- and how many got a number (`seen`/`priced`), which Auctionator KEY answered
--- (`viaLink`/`viaID`), and which Midas getter answered (`fair`/`current`/`quick`).
function Prices.Status()
    local midasN, auc, none = Prices.Tally()
    local fair, current, quick = Prices.KindTally()
    local viaLink, viaID = Prices.ViaTally()
    local seen, priced = 0, 0
    for _, source in pairs(tally) do
        seen = seen + 1
        if source ~= "none" then priced = priced + 1 end
    end
    return { midas = Prices.MidasReady(), midasVersion = Prices.MidasVersion(),
        midasPriced = midasN, midasFair = fair, midasCurrent = current, midasQuick = quick,
        auctionator = Prices.AuctionatorReady(),
        auc = auc, none = none, seen = seen, priced = priced,
        viaLink = viaLink, viaID = viaID }
end

ns.Prices = Prices
