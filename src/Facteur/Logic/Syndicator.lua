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
--     that costs nothing, so the hint code never runs and /fac debug's counters
--     do not move -- not one ns.Call error, not one ns.Call miss.
--   * Syndicator's API throws: the call is pcall'd AND run under ns.Silent, so
--     a broken API is a missing hint, not an error frame and not a counter.
--
-- Facteur can load BEFORE Syndicator (alphabetical load order), so the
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

--- One short word for /fac debug: "off", "on", "on, data warming up".
function Synd.Status()
    if not Probe() then return "off" end
    local ready = api.ready
    if not ready then return "on" end
    local ok, isReady = ns.Silent(ready)
    if not ok then return "on" end
    return isReady and "on" or "on, data warming up"
end

--- Units of ONE character inside one GetInventoryInfoByItemID answer: bags +
--- bank + incoming mail, everything else (equipped/auctions/void) left out.
---
--- QM-195: TWO different facts used to wear one nil here, and the player's
--- STOCK row for Brinwen / Clamlette Surprise read `have ?` / `short ?` because
--- of it.
---   * the API ANSWERED (`info.characters` is a table) and this name has no
---     record in it -> the toon holds ZERO of the item. That is an answer, and
---     a real 0 ("0 is never unknown").
---   * the API could not answer at all (absent, threw, not ready, or an answer
---     with no `characters` table) -> nil, because "unknown is never 0".
local function HeldFrom(info, toon)
    if type(info) ~= "table" or type(toon) ~= "string" or toon == "" then return nil end
    if type(info.characters) ~= "table" then return nil end
    local total
    for _, held in ipairs(info.characters) do
        if type(held) == "table" and ns.SameToon(held.character, toon) then
            -- equipped/auctions/void are deliberately left out: this answers
            -- "does the toon already have spare copies of this", which is bags,
            -- bank and an incoming mail pile.
            total = (total or 0) + (tonumber(held.bags) or 0) + (tonumber(held.bank) or 0)
                + (tonumber(held.mail) or 0)
        end
    end
    return total or 0
end

--- What `toon` holds of itemID right now, in units: bags + bank + mail, summed
--- over that character's records in Syndicator's summaries. 0 when the API
--- answered and this toon has no record (a real "holds none" -- QM-195); nil
--- when Syndicator cannot answer (absent, threw, not ready, or the item is a
--- battle pet cage).
function Synd.Held(toon, itemID)
    itemID = tonumber(itemID)
    if not Probe() or not itemID or type(toon) ~= "string" or toon == "" then return nil end
    -- ns.PCall gives the pcall guard and says whether the call ran at all;
    -- ns.Silent keeps a broken or absent API out of the ns.Call counters that
    -- /fac debug prints (a hint is never worth an error count).
    local ok, called, info = ns.Silent(ns.PCall,
        "Syndicator.API.GetInventoryInfoByItemID", itemID, false, false)
    if not ok or not called or type(info) ~= "table" then return nil end
    return HeldFrom(info, toon)
end

--- QM-098: what the WHOLE account holds of itemID, in units: bags + bank + mail
--- summed over EVERY character record Syndicator answers with -> { onHand, names }
--- (`names` = how many records carried a number). The bank alt and the toon you
--- are on are INCLUDED, on purpose: this is the opposite policy to SkipName /
--- Synd.Short (QM-096), because there the question is "who should RECEIVE stock"
--- (the bank alt is the sink, you keep your own floor) and here it is "how much
--- stock exists" -- for stock the bank alt is the biggest part of the inventory.
--- nil when Syndicator cannot answer (absent, threw, or the answer is not a
--- table): "don't know" is never `{ onHand = 0 }`, the caller must be able to
--- tell it from "the account holds none". An answer with an empty `characters`
--- list IS an answer: nobody holds it.
function Synd.Stock(itemID)
    itemID = tonumber(itemID)
    if not Probe() or not itemID then return nil end
    local ok, called, info = ns.Silent(ns.PCall,
        "Syndicator.API.GetInventoryInfoByItemID", itemID, false, false)
    if not ok or not called or type(info) ~= "table" or type(info.characters) ~= "table" then
        return nil
    end
    local onHand, names = 0, 0
    for _, held in ipairs(info.characters) do
        if type(held) == "table" then
            local bags, bank, mail = tonumber(held.bags), tonumber(held.bank), tonumber(held.mail)
            if bags or bank or mail then
                names = names + 1
                onHand = onHand + (bags or 0) + (bank or 0) + (mail or 0)
            end
        end
    end
    return { onHand = onHand, names = names }
end

--- The characters Facteur knows about, as plain names. Syndicator's own
--- character list first (GetAllCharacters() returns "Name-NormalizedRealm"
--- strings -- client proof: Syndicator's API/Main.lua:51), then the names the
--- addon already stores: remembered toons and the bank alt. (The purse ledger is
--- NOT read here: this answers "who might be short of this item", and a toon
--- Syndicator lacks a record for counts as short anyway.)
--- Read-only: one silent pcall, never a write into SYNDICATOR_* tables.
--- Deduped on the first word, because ns.SameToon compares the first word.
local function KnownNames()
    local names, seen = {}, {}
    local function add(n)
        if type(n) ~= "string" then return end
        n = n:match("^%s*(.-)%s*$")
        local key = n:lower():match("^(%S+)")
        if n == "" or not key or seen[key] then return end
        seen[key] = true
        names[#names + 1] = n
    end
    local all = Resolve("Syndicator.API.GetAllCharacters")
    if all then
        local ok, list = ns.Silent(all)
        if ok and type(list) == "table" then
            for _, entry in ipairs(list) do
                local n = type(entry) == "table" and (entry.character or entry.name) or entry
                if type(n) == "string" then add(n:match("^([^%-]+)") or n) end
            end
        end
    end
    local db = type(ns.db) == "table" and ns.db or {}
    if type(db.known) == "table" then for n in pairs(db.known) do add(n) end end
    -- QM-031: only the bank alt is a role any more. Older saves still carry the
    -- profession keys; they are dead and must not enter the shortfall roster.
    if type(db.roles) == "table" then add(db.roles.bank) end
    return names
end

--- QM-121: the roster, verbatim from KnownNames() -- the + ORDER popup's
--- character select is its only reader. Read-only, no behaviour change.
function Synd.Names() return KnownNames() end

--- QM-096: the roster's POLICY -- who is never REPORTED as short. The allocator
--- already applies it (Judge's FloorRoster): the toon you are on keeps its floor
--- locally, and the bank alt is the SINK for unclaimed surplus, never a
--- competing recipient. Applying the same rule here is what keeps the row hint,
--- the tooltip and /fac debug from naming somebody no stock will ever be sent
--- to -- one policy, so the three readers cannot disagree with the allocation.
--- `me` is ns.PlayerName with the UnitName fallback the rest of the addon uses,
--- read under ns.Silent: this whole file is hints, and a hint must not move the
--- ns.Call counters /fac debug prints (qm020a [8]). `bank` is nil when no bank
--- alt is set, and then only `me` is skipped.
local function MeName()
    if type(ns.PlayerName) == "function" then
        local ok, name = ns.Silent(ns.PlayerName)
        if ok and type(name) == "string" then return name end
    end
    local unitName = rawget(_G, "UnitName")
    if type(unitName) == "function" then
        local ok, name = pcall(unitName, "player")
        if ok and type(name) == "string" then return name end
    end
    return ""
end

local function SkipName()
    local me = MeName()
    local bank = type(ns.Alts) == "table" and type(ns.Alts.Bank) == "function"
        and ns.Alts:Bank() or nil
    return function(name)
        if type(name) ~= "string" or name == "" then return true end
        if me ~= "" and ns.SameToon(name, me) then return true end
        return bank ~= nil and ns.SameToon(name, bank)
    end
end

--- QM-020a: who is SHORT of itemID, i.e. every known character holding less
--- than `minimum` units, minus the toon you are on and the bank alt (QM-096:
--- SkipName -- they are the recipient's own floor and the surplus sink, never
--- "short"). Returns a list of { name, held, short } sorted by shortfall
--- (biggest first), then name. A character Syndicator has no record for holds 0
--- as far as we can tell, so it counts as short.
--- nil, "syndicator off" when Syndicator cannot answer at all -- the caller
--- must be able to tell that from an empty list ("nobody is short").
function Synd.Short(itemID, minimum)
    local id, floor = tonumber(itemID), tonumber(minimum)
    if not id or not floor or floor <= 0 then return nil, "no minimum" end
    if not Probe() then return nil, "syndicator off" end
    -- One call answers every character; a throw or a missing API is the whole
    -- feature being unavailable, not "everyone is short".
    local ok, called, info = ns.Silent(ns.PCall,
        "Syndicator.API.GetInventoryInfoByItemID", id, false, false)
    if not ok or not called or type(info) ~= "table" then return nil, "syndicator off" end
    local skip = SkipName()
    local list = {}
    for _, name in ipairs(KnownNames()) do
        if not skip(name) then
            local held = HeldFrom(info, name) or 0
            if held < floor then
                list[#list + 1] = { name = name, held = held, short = floor - held }
            end
        end
    end
    table.sort(list, function(a, b)
        if a.short == b.short then return a.name < b.name end
        return a.short > b.short
    end)
    return list
end

--- Add `row.stockHint` to the mail rows whose target already holds at least
--- STOCK_SPAN times the quantity being mailed: "Amelia has 40 [already stocked]".
--- Verdict, reason and `to` are left exactly as Judge wrote them. Since QM-193
--- the DELIVERY is bounded elsewhere (Judge:CapDeliveries, by the destination's
--- own per-character floor) -- this hint is display only and skips the rows the
--- cap already labelled, so one row never carries two answers.
--- `heldCache` (optional) is shared with the cap pass: one (toon, item) costs one
--- API call per scan, not one per consumer.
--- Returns how many rows were hinted (0 when Syndicator is absent).
function Synd:Annotate(rows, heldCache)
    if type(rows) ~= "table" or not Probe() then return 0 end
    local seen = type(heldCache) == "table" and heldCache or {}
    local hinted = 0
    for _, row in ipairs(rows) do
        local e = type(row) == "table" and row.entry
        if type(row) == "table" and row.verdict == "mail" and type(row.to) == "string"
            and type(e) == "table" and not row.questItem and not row.capWhy then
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

-- ------------------------------------------------------------- QM-125: held ids
-- The market recorder needs the WATCHLIST: every item id any character holds.
-- There is no "list my items" API, so this walks the character records
-- Syndicator publishes, through its own API door (never SYNDICATOR_DATA
-- directly -- the file's rule):
--   Syndicator.API.GetAllCharacters()            -> { "Name-NormalizedRealm", ... }
--   Syndicator.API.GetByCharacterFullName(name)  -> the character record
-- The record's shape, read out of the installed addon (v293):
--   Tracking/BagCache.lua:36-46   bags[b][slot] / bank[b][slot] =
--                                 { itemID, itemCount, itemLink, quality, ... }
--   Tracking/BagCache.lua:256-276 bankTabs[t].slots = the same shape
--   Tracking/AuctionCacheModern.lua:146-154  mail / auctions = arrays of the same
--   Core: containerInfo.{bags,bank,characterBank} = arrays of the same
-- (The ACCOUNT bank is deliberately not walked: its items belong to no
-- character, and QM-125's watchlist is "what a character holds".)
-- One walk per call; callers do it once at session start, never per auction.

--- Add one held item's id to the set. `itemID` first, the link as the fallback
--- (a very old record may carry only the link).
local function AddHeld(ids, item)
    if type(item) ~= "table" then return end
    local id = tonumber(item.itemID)
    if not id and type(item.itemLink) == "string" then
        id = tonumber(item.itemLink:match("item:(%d+)"))
    end
    if id and id > 0 then ids[id] = true end
end

--- Walk one flat list of item records (mail, auctions, containerInfo's bags).
local function AddHeldList(ids, list)
    if type(list) ~= "table" then return end
    if list.itemID then AddHeld(ids, list) end
    for _, item in pairs(list) do
        if type(item) == "table" then AddHeld(ids, item) end
    end
end

--- Walk a BAG BOOK: bag index -> slot -> item record (the shape both `bags` and
--- `bank` carry). One extra level down from AddHeldList.
local function AddHeldBags(ids, book)
    if type(book) ~= "table" then return end
    if book.itemID then AddHeld(ids, book) end
    for _, bag in pairs(book) do
        if type(bag) == "table" then
            if bag.itemID then AddHeld(ids, bag) end
            for _, item in pairs(bag) do
                if type(item) == "table" then AddHeld(ids, item) end
            end
        end
    end
end

local function AddHeldCharacter(ids, details)
    AddHeldBags(ids, details.bags)
    AddHeldBags(ids, details.bank)
    local tabs = details.bankTabs
    if type(tabs) == "table" then
        for _, tab in pairs(tabs) do
            if type(tab) == "table" then AddHeldList(ids, tab.slots) end
        end
    end
    AddHeldList(ids, details.mail)
    AddHeldList(ids, details.auctions)
    local info = details.containerInfo
    if type(info) == "table" then
        AddHeldList(ids, info.bags)
        AddHeldList(ids, info.bank)
        AddHeldList(ids, info.characterBank)
    end
end

--- QM-125: every item id any character holds, as a set `{ [itemID] = true }`.
--- bags + bank + bank tabs + mail + auctions + equipped, over every character
--- Syndicator knows. nil when Syndicator cannot answer (absent, its API threw,
--- or it has no such functions) -- "no watchlist" must be tellable from "an empty
--- one". Read-only: one silent pcall per character, no write into SYNDICATOR_*.
function Synd.HeldIDs()
    local all = Resolve("Syndicator.API.GetAllCharacters")
    local one = Resolve("Syndicator.API.GetByCharacterFullName")
        or Resolve("Syndicator.API.GetCharacter")
    if not all or not one then return nil end
    local ok, ids = pcall(function()
        local got = {}
        local okAll, names = ns.Silent(all)
        if not okAll or type(names) ~= "table" then return nil end
        for i = 1, #names do
            if type(names[i]) == "string" and names[i] ~= "" then
                local okOne, details = ns.Silent(one, names[i])
                if okOne and type(details) == "table" then
                    AddHeldCharacter(got, details)
                end
            end
        end
        return got
    end)
    if not ok or type(ids) ~= "table" then return nil end
    return ids
end

ns.Synd = Synd

-- Facteur loads before Syndicator, so the answer given at load time is
-- usually "off". Ask again when Syndicator's own files are in.
local watcher = CreateFrame("Frame")
watcher:RegisterEvent("ADDON_LOADED")
watcher:SetScript("OnEvent", function(_, _, addon)
    if addon == "Syndicator" then Synd.Invalidate() end
end)
