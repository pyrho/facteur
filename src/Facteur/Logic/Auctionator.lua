-- Logic/Auctionator.lua
-- QM-081: the ONE Auctionator shopping list this addon owns.
--
-- Auctionator 357 keeps its shopping lists in `AUCTIONATOR_SHOPPING_LISTS`
-- (Auctionator.toc:23) as an ARRAY of records
-- `{ name = <string>, items = { <string>, ... }, isTemporary = <bool> }`
-- (Source/Shopping/Mixins/ListManager.lua:Create, List.lua:GetItemByIndex).
-- `items` are ITEM NAME STRINGS -- there is no quantity field in a shopping
-- list anywhere under Source/Shopping/. That limit is the point of this card:
--
--   names travel to Auctionator; the COUNTS stay in Facteur's Orders tab.
--
-- So a name is written ONCE per ordered item. Repeating it ("Arrow" x5) would
-- draw five identical rows the player would buy five stacks of.
--
-- What is written, exactly:
--   * one record named `Facteur orders` -- fixed, documented, exact-match;
--   * one entry per DISTINCT item with an open (requested / ready / in_transit)
--     order, sorted by Auctionator's own rule (lower(name), then name) so the
--     list never shuffles between syncs;
--   * an item whose name the client cannot answer yet is NOT written (a name
--     that will not match is worse than a missing row): it is reported as
--     `name pending` and the sync retries on GET_ITEM_INFO_RECEIVED;
--   * items no longer ordered are removed; when NO order is open the record is
--     removed entirely, and so is a record left over from a run where Orders
--     was switched OFF (the list is TEMPORARY: it does not outlive the feature).
--     QM-212: the press is what the player reads as "make my list" -- the click
--     refreshes it and says so; the Ctrl+C box is only the fallback for a table
--     write that could not take.
--
-- Every other list is the player's: never renamed, never deleted, never
-- reordered. The record we own is found by exact name and updated in place.
--
-- Fail closed: if the saved table is not the shape above (an Auctionator
-- update, or a hand-edited save), the sync writes NOTHING and says why. It
-- never guesses at a field and never half-writes a list.
--
-- Feature flag: ns.db.flags.orders (QM-080). While it is off nothing is
-- written; QM-212 added the ONE exception -- our own record is REMOVED, so a
-- list created while the feature was on cannot sit in Auctionator forever.
--
-- Also here: the copyable batch string (`Facteur orders^item 1^item 2`), which
-- is exactly Auctionator.Shopping.Lists.BatchImportFromString's format
-- (Source/Shopping/ImportExport.lua:GetBatchExportString), for the case where
-- the table write cannot take (another machine) or the player wants to merge it
-- into a list of their own.

local _, ns = ...

local A = {}

--- The list this addon owns. Fixed and documented: the UI, `/fac orders list`
--- and the batch string all read it from here.
A.NAME = "Facteur orders"

--- The Auctionator build this file was written against. Reported, not gated on:
--- the real gate is the record SHAPE (Shape below), which is what the write
--- actually depends on.
A.VERSION = 357

-- Session state. All of it read-only for /fac debug and the suite.
local S = {
    syncs = 0,     -- Sync() calls that reached the write path (flag on, addon there, shape ok)
    writes = 0,    -- syncs that CHANGED the saved table
    removed = 0,   -- syncs that removed our record (no order left)
    fails = 0,     -- shape refusals
    notified = 0,  -- Auctionator's EventBus refreshes
    pending = {},  -- item ids whose name the client could not answer
    pendingSet = {},
    last = nil,
    why = nil,
    hook = nil,
}

local function Lower(text) return tostring(text or ""):lower() end

--- Auctionator's own list sort rule (ListManagerMixin:Sort): case-insensitive
--- name, with the exact spelling as the tie-break. Quoting the same rule here
--- means the player's "Sort" button cannot reorder our entries.
local function Before(left, right)
    local ll, lr = Lower(left), Lower(right)
    if ll == lr then return left < right end
    return ll < lr
end

local function SortNames(names)
    table.sort(names, Before)
    return names
end

-- ------------------------------------------------------------- is it there?

local function Addons()
    local api = rawget(_G, "C_AddOns")
    return type(api) == "table" and api or nil
end

--- Is Auctionator installed? Its own globals answer once it has loaded; before
--- that the client's addon list still knows it, so a load-order race can never
--- read as "not installed" and disable a button that would work.
function A.Installed()
    if type(rawget(_G, "Auctionator")) == "table" then return true end
    local api = Addons()
    if not api then return false end
    local fn = api.DoesAddOnExist or api.IsAddOnLoaded
    if type(fn) ~= "function" then return false end
    local ok, yes = pcall(fn, "Auctionator")
    return ok and yes == true
end

--- The installed version string ("357"), or nil when the client will not say.
function A.Version()
    local api = Addons()
    local fn = api and api.GetAddOnMetadata
    if type(fn) ~= "function" then return nil end
    local ok, version = pcall(fn, "Auctionator", "Version")
    if ok and type(version) == "string" and version ~= "" then return version end
    return nil
end

-- ------------------------------------------------------------------ the shape

--- Can the saved table be written safely? nil is fine (we create it). Anything
--- that is not an array of `{ name = string, items = table }` is a shape this
--- addon does not understand, and the sync fails closed rather than guess.
local function Shape(lists)
    if lists == nil then return true end
    if type(lists) ~= "table" then return false, "AUCTIONATOR_SHOPPING_LISTS is not a table" end
    for i = 1, #lists do
        local rec = lists[i]
        if type(rec) ~= "table" or type(rec.name) ~= "string" or type(rec.items) ~= "table" then
            return false, ("record #%d is not { name, items }"):format(i)
        end
    end
    return true
end

--- Where our record goes to keep the array in Auctionator's sorted order.
local function PlaceFor(lists, name)
    for i = 1, #lists do
        local other = lists[i] and lists[i].name
        if type(other) == "string" and Before(name, other) then return i end
    end
    return #lists + 1
end

-- ---------------------------------------------------------------- what to say

--- The item's NAME, asked FRESH: nil means the client's cache is cold.
--- Deliberately not ns.Orders.Name, whose session cache keeps a nil name for
--- the rest of the session -- a pending row read through it could never resolve.
local function ItemName(itemID)
    local name = ns.Call({ "C_Item.GetItemInfo", "GetItemInfo" }, tonumber(itemID))
    if type(name) == "string" and name ~= "" then return name end
    return nil
end

--- What the list SHOULD hold right now.
---   names    sorted, one entry per distinct item with an open order
---   pending  sorted item ids whose name the client cannot answer yet
---   distinct how many distinct items have an open order
--- QM-216: read the page's OWN rule -- `state = "open"` keeps a row only when
--- `requested > 0` and it is not filled/cancelled (Logic/Orders.lua). A keep
--- floor (`hold` with no `order`) is a minimum, not an order, so it never enters
--- this list -- the `state = "all"` this used to pass kept every saved floor and
--- inflated the button with items nobody ordered.
function A.Wanted()
    local names, pending = {}, {}
    local seen, seenName = {}, {}
    local distinct = 0
    local orders = ns.Orders
    local rows = {}
    if type(orders) == "table" and type(orders.Deficits) == "function" then
        local ok, got = pcall(orders.Deficits, nil, { state = "open" })
        if ok and type(got) == "table" then rows = got end
    end
    for _, row in ipairs(rows) do
        local id = tonumber(row.itemID)
        if id and not seen[id] then
            seen[id] = true
            distinct = distinct + 1
            local name = ItemName(id)
            -- two ids can share a name (a suffix, a re-issue): Auctionator would
            -- draw two identical rows, so the name is written once.
            if name and not seenName[name] then
                seenName[name] = true
                names[#names + 1] = name
            elseif not name then
                pending[#pending + 1] = id
            end
        end
    end
    SortNames(names)
    table.sort(pending)
    return names, pending, distinct
end

--- The copyable batch string, in Auctionator's own format:
--- `Facteur orders^item 1^item 2` (ImportExport.lua). "" when nothing is open.
function A.String()
    local names = A.Wanted()
    if #names == 0 then return "" end
    return A.NAME .. "^" .. table.concat(names, "^")
end

--- The batch string, for the player to copy BY HAND. Returns ok, text|why.
--- This module never calls CopyToClipboard: it is HasRestrictions in the client's
--- own API docs, and the real client REFUSED this addon's call (BugGrabber,
--- ADDON_ACTION_FORBIDDEN 'UNKNOWN()', 2026-12-05). A refused call raises no Lua
--- error, so the old A.Copy answered `true` for a clipboard it never touched and
--- the click said "copied". The UI shows the text selected in a box instead and
--- the player presses Ctrl+C (UI/Orders.lua, UI.CopyOpen).
function A.Export()
    local text = A.String()
    if text == "" then return false, "no open orders" end
    return true, text
end

-- --------------------------------------------------------------- the sync

--- Tell Auctionator's own UI the list changed. Its EventBus REFUSES an
--- unregistered source (`Fire` errors), so the source is registered for the two
--- fires and released again; the whole thing is one pcall because a UI refresh
--- must never be able to fail the write. Returns true when it fired.
local function Notify()
    local addon = rawget(_G, "Auctionator")
    if type(addon) ~= "table" then return false end
    local bus = rawget(addon, "EventBus")
    local shopping = rawget(addon, "Shopping")
    local events = type(shopping) == "table" and rawget(shopping, "Events") or nil
    if type(bus) ~= "table" or type(events) ~= "table" or type(bus.Fire) ~= "function" then
        return false
    end
    local item, meta = rawget(events, "ListItemChange"), rawget(events, "ListMetaChange")
    if not item and not meta then return false end
    local ok = pcall(function()
        if type(bus.RegisterSource) == "function" then bus:RegisterSource(A, "Facteur") end
        if item then bus:Fire(A, item, A.NAME) end
        if meta then bus:Fire(A, meta, A.NAME) end
        if type(bus.UnregisterSource) == "function" then bus:UnregisterSource(A) end
    end)
    return ok and true or false
end

--- QM-212: delete OUR record -- the exact `A.NAME`, shape-checked -- and
--- nothing else. Used when the feature is OFF, so the list cannot outlive it.
--- Returns true when a record was removed. Never creates the table and never
--- guesses: no Auctionator, no table, or a shape this build does not understand
--- all mean "touch nothing" (the same fail-closed rule as the write path).
local function RemoveOurs()
    if not A.Installed() then return false end
    local lists = rawget(_G, "AUCTIONATOR_SHOPPING_LISTS")
    if type(lists) ~= "table" then return false end
    if not Shape(lists) then return false end
    local removed = false
    for i = #lists, 1, -1 do
        if lists[i].name == A.NAME then
            table.remove(lists, i)
            removed = true
        end
    end
    return removed
end

--- Bring `Facteur orders` in line with the open orders. Idempotent: a second
--- run with the same orders leaves the saved table byte-identical.
--- Returns { wrote, count, pending, distinct, why }.
function A.Sync(now)
    local orders = ns.Orders
    if type(orders) ~= "table" or type(orders.On) ~= "function" or not orders.On() then
        -- QM-212: the list is TEMPORARY. Off means gone -- this used to return
        -- before the table was read at all, so the last `Facteur orders` record
        -- sat in Auctionator forever after the feature was switched off.
        local removed = RemoveOurs()
        if removed then
            S.removed = S.removed + 1
            if Notify() then S.notified = S.notified + 1 end
        end
        S.why = "orders off"
        S.last = {
            wrote = false, why = S.why, count = 0, pending = 0, distinct = 0,
            removed = removed,
        }
        return S.last
    end
    local names, pending, distinct = A.Wanted()
    S.pending, S.pendingSet = pending, {}
    for _, id in ipairs(pending) do S.pendingSet[id] = true end

    if not A.Installed() then
        -- nothing is written and no table is created: an addon that is not here
        -- gets no saved variables from us
        S.why = "Auctionator not installed"
        S.last = { wrote = false, why = S.why, count = 0, pending = #pending, distinct = distinct }
        return S.last
    end

    local lists = rawget(_G, "AUCTIONATOR_SHOPPING_LISTS")
    local shapeOk, shapeWhy = Shape(lists)
    if not shapeOk then
        S.fails = S.fails + 1
        S.why = shapeWhy
        -- a refusal the player cannot see is a silent failure: say it once, not
        -- once per scan (Observe syncs on every bag reading).
        if S.fails == 1 then
            ns.Print("orders: Auctionator's list data is not the shape this build "
                .. "wrote (" .. tostring(shapeWhy) .. ") - nothing was saved")
        end
        S.last = { wrote = false, why = shapeWhy, count = 0, pending = #pending, distinct = distinct }
        return S.last
    end

    -- every ordered item is unresolved: leave the player's list exactly as it is
    -- and wait for GET_ITEM_INFO_RECEIVED rather than deleting rows we cannot name
    if distinct > 0 and #names == 0 then
        S.why = "names pending"
        S.last = { wrote = false, why = S.why, count = 0, pending = #pending, distinct = distinct }
        return S.last
    end

    if type(lists) ~= "table" then
        lists = {}
        _G.AUCTIONATOR_SHOPPING_LISTS = lists     -- assign back: the SV exists now
    end

    -- the record we own: exact name. A duplicate of OUR name collapses to the
    -- first one (still ours); no other name is ever touched.
    local at
    for i = 1, #lists do
        if lists[i].name == A.NAME then at = i break end
    end
    for i = #lists, 1, -1 do
        if i ~= at and lists[i].name == A.NAME then table.remove(lists, i) end
    end

    local wrote = false
    local rec = at and lists[at] or nil
    if #names == 0 then
        if rec then
            table.remove(lists, at)
            wrote = true
            S.removed = S.removed + 1
        end
    elseif not rec then
        rec = { name = A.NAME, items = names, isTemporary = false }
        table.insert(lists, PlaceFor(lists, A.NAME), rec)
        wrote = true
    else
        local same = #rec.items == #names
        if same then
            for i = 1, #names do
                if rec.items[i] ~= names[i] then same = false break end
            end
        end
        if not same then
            rec.items = names
            wrote = true
        end
    end

    S.syncs = S.syncs + 1
    if wrote then
        S.writes = S.writes + 1
        if Notify() then S.notified = S.notified + 1 end
    end
    S.why = nil
    S.last = {
        at = tonumber(now) or ns.Now(), wrote = wrote, count = #names,
        pending = #pending, distinct = distinct, removed = (#names == 0),
    }
    return S.last
end

--- What the ORDERS button and /fac debug show. Cheap: one model walk.
function A.State()
    local names, pending, distinct = A.Wanted()
    local orders = ns.Orders
    return {
        installed = A.Installed(), count = #names, pending = #pending,
        distinct = distinct,
        on = (type(orders) == "table" and type(orders.On) == "function" and orders.On()) or false,
    }
end

--- QM-212: the `/fac debug` list line -- what the SAVED table holds right now,
--- not what the model wants. `list="Facteur orders" present=N items` / `absent` /
--- `unreadable (<why>)`, plus `(orders off)` while the flag is off, so a stale
--- list is visible instead of inferred. READ-ONLY: it never writes or fixes.
function A.DebugLine()
    local head = 'list="' .. A.NAME .. '" '
    if not A.Installed() then return head .. "absent (Auctionator not installed)" end
    local lists = rawget(_G, "AUCTIONATOR_SHOPPING_LISTS")
    if lists == nil then return head .. "absent" end
    local shapeOk, shapeWhy = Shape(lists)
    if not shapeOk then return head .. "unreadable (" .. tostring(shapeWhy) .. ")" end
    local rec
    for i = 1, #lists do
        if lists[i].name == A.NAME then rec = lists[i] break end
    end
    if not rec then return head .. "absent" end
    local count = #rec.items
    local text = head .. ("present=%d item%s"):format(count, count == 1 and "" or "s")
    local orders = ns.Orders
    if type(orders) ~= "table" or type(orders.On) ~= "function" or not orders.On() then
        text = text .. " (orders off)"
    end
    return text
end

--- The button's label: it names the LIST it writes (QM-212), not the clipboard,
--- and adds the honest note when a name is still pending or Auctionator is absent.
function A.Label()
    local state = A.State()
    if not state.installed then return "Auctionator not installed" end
    local text = ("FACTEUR ORDERS \194\183 %d item%s"):format(state.count,
        state.count == 1 and "" or "s")
    if state.pending > 0 then
        text = text .. (" \194\183 %d name pending"):format(state.pending)
    end
    return text
end

--- The tooltip's honesty sentence -- the card's wording, in ONE place.
--- (The em dash is written escaped so the file stays ASCII, like the `\194\183`
--- separator above.)
A.TIP = "What it holds: one name per open order (no counts, no prices)."

-- --------------------------------------------------------------- the events

--- PLAYER_ENTERING_WORLD is the third sync moment the card names: Auctionator's
--- saved variables may not exist yet while this file loads, so the table is
--- created (or updated) once the world is up. GET_ITEM_INFO_RECEIVED is the
--- retry for a `name pending` row -- and only for one, so the event that fires
--- for every bag item costs nothing.
local function EnsureHook()
    if S.hook then return S.hook end
    if type(CreateFrame) ~= "function" then return nil end
    local frame = CreateFrame("Frame", "FacteurOrdersAuctionator", UIParent)
    frame:RegisterEvent("PLAYER_ENTERING_WORLD")
    frame:RegisterEvent("GET_ITEM_INFO_RECEIVED")
    frame:SetScript("OnEvent", function(_, event, arg1)
        if event == "GET_ITEM_INFO_RECEIVED" then
            local id = tonumber(arg1)
            if not id or not S.pendingSet[id] then return end
        end
        pcall(A.Sync)
    end)
    S.hook = frame
    return frame
end

--- Read-only state for the suite and a paste-back.
function A.Info()
    return {
        name = A.NAME, version = A.Version(), installed = A.Installed(),
        syncs = S.syncs, writes = S.writes, removed = S.removed,
        fails = S.fails, notified = S.notified,
        pending = S.pending, last = S.last, why = S.why,
        hooked = S.hook ~= nil,
    }
end

EnsureHook()
ns.ShopList = A
