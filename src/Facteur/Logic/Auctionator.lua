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
--
-- QM-228 -- counts AND the trip. Two things changed under the same contract:
--
--   1. A shopping list CAN carry a quantity. Auctionator's own format has a
--      quantity field (its v1 API: `ConvertToSearchString{ ..., quantity = n }`
--      -> a term string, `CreateShoppingList(callerID, name, terms)` -> the
--      list; Source/API/v1/ShoppingLists.lua, and the Shopping row hands
--      `quantity` to the buy screen's amount -- Source_ModernAH/Tabs/Buying/
--      Commodity/Mixins/Main.lua:66 `rowData.purchaseQuantity or 1`). So the
--      list is written through that API when the build HAS it, and each term
--      carries the row's own BUY number (`requested - held - in transit`, the
--      same number the ORDERS page draws) -- never the raw `order`: buying 20
--      when the bank alt already holds 5 is a bug the player feels.
--      The direct `AUCTIONATOR_SHOPPING_LISTS` write stays as the fallback for
--      a build without v1 (and for a term the API refuses to build), so
--      QM-212/216's contract is untouched: created on press, refreshed when the
--      orders change, removed when ORDERS is off or nothing is open, other
--      lists never touched.
--
--   2. One press does the trip: refresh the list, open the AH frame when the
--      player is at an auctioneer, select Auctionator's Shopping tab through
--      its bundled LibAHTab-1-0, and expand our list in its ListsContainer
--      (Source/Tabs/Shopping/Mixins/ListsContainer.lua:ExpandList). Every step
--      is probed and guarded: no LibAHTab, no Shopping frame, or no auctioneer
--      is a sentence in chat, never a silent no-op and never an invented API.

local _, ns = ...

local A = {}

--- The list this addon owns. Fixed and documented: the UI, `/fac orders list`
--- and the batch string all read it from here.
A.NAME = "Facteur orders"

--- The Auctionator build this file was written against. Reported, not gated on:
--- the real gate is the record SHAPE (Shape below), which is what the write
--- actually depends on -- plus, since QM-228, the v1 API probe (Api below).
A.VERSION = 357

--- QM-228: the Shopping tab's id in Auctionator's tab library. It is
--- "AuctionatorTabs_" .. details.name with `name = "Shopping"`
--- (Source_ModernAH/Tabs/Main.lua:20 registers it, TabContainer.lua:31 builds
--- the id: `local buttonFrameName = "AuctionatorTabs_" .. details.name`).
--- Never a frame name guessed from memory: the id exists only once that
--- registration ran, which is why SelectTab asks LibAHTab whether it exists.
A.TABID = "AuctionatorTabs_Shopping"

--- The caller id every Auctionator API call carries (its own contract:
--- "Use the name of your add-on", Source/API/Internal.lua).
A.CALLER = "Facteur"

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
    -- QM-228: which path the last sync took, why the API path was not taken,
    -- and what the last trip managed (read by /fac debug).
    path = nil,        -- "api" | "table" | nil (nothing written this session)
    apiErr = nil,      -- the API path was tried and fell back: why
    tab = nil,         -- "selected" | the reason the tab was not selected
    ah = nil,          -- "open" | "opened" | the reason the AH was not opened
    trip = nil,        -- the last Trip() report (the UI's sentence)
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
---   qty      (QM-228) name -> the row's BUY number: requested - (held + in
---            transit), floored at 0. The ORDERS page's own column, so the
---            Auctionator list asks for what is still MISSING, not for the raw
---            order. Two rows that collapse to one name (the same item ordered
---            by two toons) keep the FIRST row's number -- today's dedupe rule,
---            unchanged: this card adds a quantity, it does not re-model orders.
--- QM-216: read the page's OWN rule -- `state = "open"` keeps a row only when
--- `requested > 0` and it is not filled/cancelled (Logic/Orders.lua). A keep
--- floor (`hold` with no `order`) is a minimum, not an order, so it never enters
--- this list -- the `state = "all"` this used to pass kept every saved floor and
--- inflated the button with items nobody ordered.
function A.Wanted()
    local names, pending, qty = {}, {}, {}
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
                qty[name] = math.max(0, math.floor(tonumber(row.buy) or 0))
            elseif not name then
                pending[#pending + 1] = id
            end
        end
    end
    SortNames(names)
    table.sort(pending)
    return names, pending, distinct, qty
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

--- Our record in a saved-table-shaped array, or nil. Exact name only.
local function Find(lists)
    if type(lists) ~= "table" then return nil end
    for i = 1, #lists do
        local rec = lists[i]
        if type(rec) == "table" and rec.name == A.NAME then return rec, i end
    end
    return nil
end

--- Auctionator's shopping ListManager, when this build exposes it. Read, never
--- assumed: it is an INTERNAL object (Source/Shopping/Mixins/ListManager.lua),
--- so every call site is pcall'd and a shape change means "not reachable",
--- never a crash and never a guessed method name.
local function Manager()
    local addon = rawget(_G, "Auctionator")
    local shopping = type(addon) == "table" and rawget(addon, "Shopping") or nil
    local manager = type(shopping) == "table" and rawget(shopping, "ListManager") or nil
    if type(manager) ~= "table" then return nil end
    return manager
end

--- QM-228: Auctionator's public v1 API, when the installed build HAS the two
--- shopping-list functions. A function probe, not a version compare: a build
--- that kept the names keeps working, and one that dropped them answers nil ->
--- the table path. Never invent a C_/API name: both are from its own source
--- (Source/API/v1/ShoppingLists.lua).
local function Api()
    local addon = rawget(_G, "Auctionator")
    local api = type(addon) == "table" and rawget(addon, "API") or nil
    local v1 = type(api) == "table" and rawget(api, "v1") or nil
    if type(v1) ~= "table" then return nil end
    if type(rawget(v1, "ConvertToSearchString")) ~= "function" then return nil end
    if type(rawget(v1, "CreateShoppingList")) ~= "function" then return nil end
    return v1
end

--- The list as TERM STRINGS, one per name, each carrying its quantity:
---   '"Sharp Arrow";;;;;;;;;;;;12'
--- which is exactly what Auctionator's own API test asserts its converter
--- returns (Source/API/v1/ShoppingLists.lua:195). nil + why when the build
--- refuses to build one -- a half-written list is worse than the fallback.
local function Terms(v1, names, qty)
    local out = {}
    for _, name in ipairs(names) do
        local want = tonumber(qty and qty[name]) or 0
        local ok, term = pcall(v1.ConvertToSearchString, A.CALLER, {
            searchString = name, isExact = true, quantity = want,
        })
        if not ok or type(term) ~= "string" or term == "" then
            return nil, tostring(term)
        end
        out[#out + 1] = term
    end
    return out
end

--- Same items, same order? The API path's idempotency: an unchanged list is not
--- re-created, so a bag scan cannot churn Auctionator's UI every time.
local function Same(left, right)
    if type(left) ~= "table" or type(right) ~= "table" then return false end
    if #left ~= #right then return false end
    for i = 1, #right do
        if left[i] ~= right[i] then return false end
    end
    return true
end

-- forward: the API path's empty-list case is OUR removal, defined below.
local RemoveOurs

--- Write the list through the v1 API. Returns wrote, why:
---   true        the record changed (created or replaced)
---   false       it was already identical (no call made)
---   nil, why    the API refused / threw / did not write -> the caller falls
---               back to the table path and /fac debug names the reason.
local function ApiWrite(v1, terms, lists)
    -- nothing open: the API has no delete, so OUR record goes the same way the
    -- table path removes it (ListManager first, the table sweep as the proof).
    if #terms == 0 then return RemoveOurs() end
    local rec = Find(lists)
    if rec and Same(rec.items, terms) then return false end
    local ok, err = pcall(v1.CreateShoppingList, A.CALLER, A.NAME, terms)
    if not ok then return nil, tostring(err) end
    -- the API answered, but did it write? Its own contract replaces the list; a
    -- build whose ListManager is not initialised can silently do nothing.
    local now = Find(rawget(_G, "AUCTIONATOR_SHOPPING_LISTS"))
    if not now or not Same(now.items, terms) then
        return nil, "the API answered but the list does not hold the terms"
    end
    return true
end


--- QM-212: delete OUR record -- the exact `A.NAME`, shape-checked -- and nothing
--- else. Used when the feature is OFF, so the list cannot outlive it.
--- Returns true when a record was removed. Never creates the table and never
--- guesses: no Auctionator, no table, or a shape this build does not understand
--- all mean "touch nothing" (the same fail-closed rule as the write path).
--- QM-228: when Auctionator's own ListManager is reachable it is told FIRST, so
--- a Shopping tab that is open drops the row on the event it fires; the table
--- sweep below is then the proof the record is gone (both paths, one guarantee).
RemoveOurs = function()
    if not A.Installed() then return false end
    local lists = rawget(_G, "AUCTIONATOR_SHOPPING_LISTS")
    if type(lists) ~= "table" then return false end
    if not Shape(lists) then return false end
    local had = false
    for i = 1, #lists do
        if lists[i].name == A.NAME then had = true break end
    end
    local manager = Manager()
    if manager and had
        and type(rawget(manager, "GetIndexForName")) == "function"
        and type(rawget(manager, "Delete")) == "function" then
        local ok, idx = pcall(manager.GetIndexForName, manager, A.NAME)
        if ok and idx ~= nil then pcall(manager.Delete, manager, A.NAME) end
    end
    for i = #lists, 1, -1 do
        if lists[i].name == A.NAME then
            table.remove(lists, i)
            had = true
        end
    end
    return had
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
        S.path = nil
        S.last = {
            wrote = false, why = S.why, count = 0, pending = 0, distinct = 0,
            removed = removed,
        }
        return S.last
    end
    local names, pending, distinct, qty = A.Wanted()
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

    -- QM-228: the API path, when this build has it. A function probe decides
    -- (Api), never a version compare; a build without v1 -- or a term its own
    -- converter refuses to build, or an API that throws -- falls through to the
    -- direct table write below, and /fac debug says which path ran and why.
    local v1 = Api()
    if v1 then
        local terms, termWhy = Terms(v1, names, qty)
        local wrote, apiWhy
        if terms then
            wrote, apiWhy = ApiWrite(v1, terms, lists)
        else
            apiWhy = "ConvertToSearchString refused: " .. tostring(termWhy)
        end
        if wrote ~= nil then
            S.syncs = S.syncs + 1
            local removed = (#names == 0)
            if wrote then
                S.writes = S.writes + 1
                if removed then S.removed = S.removed + 1 end
                if Notify() then S.notified = S.notified + 1 end
            end
            S.path, S.apiErr, S.why = "api", nil, nil
            S.last = {
                at = tonumber(now) or ns.Now(), path = "api", wrote = wrote,
                count = #names, pending = #pending, distinct = distinct,
                removed = removed,
            }
            return S.last
        end
        S.apiErr = tostring(apiWhy)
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
    S.path, S.why = "table", nil
    S.last = {
        at = tonumber(now) or ns.Now(), path = "table", wrote = wrote, count = #names,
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
--- QM-228 adds the two things a bug report about the press needs: `path=api|table`
--- (which write path ran, `-` = nothing written this session and why) and
--- `tab=selected|<reason>|-` (whether the Shopping tab switch was attempted and
--- how it ended), plus `api="<why>"` when the API path was tried and fell back.
function A.DebugLine()
    local head = 'list="' .. A.NAME .. '" '
    local text
    if not A.Installed() then
        text = head .. "absent (Auctionator not installed)"
    else
        local lists = rawget(_G, "AUCTIONATOR_SHOPPING_LISTS")
        local rec
        if lists == nil then
            text = head .. "absent"
        else
            local shapeOk, shapeWhy = Shape(lists)
            if not shapeOk then
                text = head .. "unreadable (" .. tostring(shapeWhy) .. ")"
            else
                for i = 1, #lists do
                    if lists[i].name == A.NAME then rec = lists[i] break end
                end
                if not rec then
                    text = head .. "absent"
                else
                    local count = #rec.items
                    text = head .. ("present=%d item%s"):format(count, count == 1 and "" or "s")
                    local orders = ns.Orders
                    if type(orders) ~= "table" or type(orders.On) ~= "function" or not orders.On() then
                        text = text .. " (orders off)"
                    end
                end
            end
        end
    end
    text = text .. (" path=%s tab=%s"):format(tostring(S.path or "-"), tostring(S.tab or "-"))
    if S.apiErr then text = text .. ' api="' .. tostring(S.apiErr) .. '"' end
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
--- QM-228: the counts ARE in the list now (the same BUY number the page draws),
--- so the sentence stops claiming the opposite.
A.TIP = "What it holds: one line per open order, with the number still to buy (no prices)."

-- --------------------------------------------------- QM-228: the one-click trip
-- Press order, exactly: refresh/create the list (Sync, above), open the AH frame
-- when the player is AT an auctioneer, select Auctionator's Shopping tab, and
-- expand our list in its ListsContainer. Every step is a probe + pcall: an
-- unreachable step is a reason in the report, never an error and never an
-- invented method. Source for each call site:
--   TabContainer.lua:31  -- tab id "AuctionatorTabs_" .. details.name
--   LibAHTab.lua         -- lib:GetLibrary("LibAHTab-1-0"), lib:SetSelected(id), lib:DoesIDExist(id)
--   Shopping/Mixins/Main.lua:315-328 -- ContainerTabs:SetView(Lists) + ListsContainer:ExpandList(list)
--   and Expansion itself: ListsContainer.lua:65 ExpandList(list)
--   Blizzard's own bootstrap (Blizzard_AuctionHouseUI_Bootstrap.lua:7) opens the
--   frame with ShowUIPanel(AuctionHouseFrame).

--- Is the player AT an auctioneer (AH frame open, or interacting with one)?
--- True + "open"/"interacting", or false + "not at an auctioneer".
function A.AtAuctioneer()
    local frame = rawget(_G, "AuctionHouseFrame")
    if type(frame) == "table" and type(rawget(frame, "IsShown")) == "function" then
        local ok, shown = pcall(frame.IsShown, frame)
        if ok and shown == true then return true, "open" end
    end
    local api = rawget(_G, "C_PlayerInteractionManager")
    local enum = rawget(_G, "Enum")
    local types = type(enum) == "table" and rawget(enum, "PlayerInteractionType") or nil
    local kind = type(types) == "table" and rawget(types, "Auctioneer") or nil
    if type(api) == "table" and type(rawget(api, "IsInteractingWithNpcOfType")) == "function"
        and kind ~= nil then
        local ok, yes = pcall(api.IsInteractingWithNpcOfType, kind)
        if ok and yes == true then return true, "interacting" end
    end
    return false, "not at an auctioneer"
end

--- Open the AH frame when needed. NOT when the player is nowhere near an
--- auctioneer: the frame would come up empty, and the card's rule is one honest
--- sentence instead (the list is still refreshed by Sync).
function A.OpenAH()
    local here, how = A.AtAuctioneer()
    if not here then return false, "not at an auctioneer" end
    if how == "open" then return true, "open" end
    local frame = rawget(_G, "AuctionHouseFrame")
    if type(frame) ~= "table" then return false, "the auction house frame is not loaded" end
    local show = rawget(_G, "ShowUIPanel")
    local ok = type(show) == "function" and pcall(show, frame) or false
    if not ok and type(rawget(frame, "Show")) == "function" then
        ok = pcall(frame.Show, frame)
    end
    -- say "opened" only if it IS shown: a call that returned without drawing
    -- would otherwise make the chat line claim an auction house the player
    -- cannot see.
    if ok and type(rawget(frame, "IsShown")) == "function" then
        local okShown, shown = pcall(frame.IsShown, frame)
        if not okShown or shown ~= true then ok = false end
    end
    if not ok then return false, "the auction house frame would not open" end
    return true, "opened"
end

--- Select Auctionator's Shopping tab. Its tab library answers whether the id
--- exists, so a build with no Shopping tab (or one that has not created its
--- tabs yet) refuses here instead of throwing SetSelected's own error.
function A.SelectTab()
    local stub = rawget(_G, "LibStub")
    if type(stub) ~= "table" or type(rawget(stub, "GetLibrary")) ~= "function" then
        return false, "no LibAHTab"
    end
    local ok, lib = pcall(stub.GetLibrary, stub, "LibAHTab-1-0")
    if not ok or type(lib) ~= "table" or type(rawget(lib, "SetSelected")) ~= "function" then
        return false, "no LibAHTab"
    end
    if type(rawget(lib, "DoesIDExist")) == "function" then
        local okId, exists = pcall(lib.DoesIDExist, lib, A.TABID)
        if not okId or exists ~= true then return false, "the Shopping tab is not registered" end
    end
    local okSet, err = pcall(lib.SetSelected, lib, A.TABID)
    if not okSet then return false, tostring(err) end
    return true, "selected"
end

--- Expand OUR list in the Shopping tab's list view, so the player lands on rows
--- instead of a collapsed header. The manager is Auctionator's own; the list
--- object is what ExpandList takes (`self.expandedList = list; Populate()`).
function A.ExpandList()
    local frame = rawget(_G, "AuctionatorShoppingFrame")
    local container = type(frame) == "table" and rawget(frame, "ListsContainer") or nil
    if type(container) ~= "table" or type(rawget(container, "ExpandList")) ~= "function" then
        return false, "the Shopping tab's list view is not built"
    end
    local manager = Manager()
    if not manager or type(rawget(manager, "GetIndexForName")) ~= "function"
        or type(rawget(manager, "GetByIndex")) ~= "function" then
        return false, "Auctionator's list manager is not reachable"
    end
    local okIdx, idx = pcall(manager.GetIndexForName, manager, A.NAME)
    if not okIdx or idx == nil then return false, "our list is not in Auctionator's manager" end
    local okRec, list = pcall(manager.GetByIndex, manager, idx)
    if not okRec or type(list) ~= "table" then return false, "our list could not be read" end
    local okEx, err = pcall(container.ExpandList, container, list)
    if not okEx then return false, tostring(err) end
    return true, "expanded"
end

--- The press: Sync, then the trip. Returns the sync report with `trip` added:
---   trip = { attempted, ah = "open"|"opened"|<why>, tab = "selected"|<why>,
---            list = "expanded"|<why> }
--- Nothing to buy (count 0) or Auctionator absent: no trip at all -- the chat
--- line already says what happened to the list.
function A.Trip(now)
    local report = A.Sync(now)
    local trip = { attempted = false }
    report.trip = trip
    S.trip, S.tab, S.ah = report, nil, nil
    if not A.Installed() or (tonumber(report.count) or 0) == 0 or report.why ~= nil then
        return report
    end
    trip.attempted = true
    local here, ahWhy = A.OpenAH()
    trip.ah, S.ah = tostring(ahWhy), tostring(ahWhy)
    if not here then
        trip.tab, S.tab = "skipped", "skipped"
        return report
    end
    local selected, tabWhy = A.SelectTab()
    trip.tab = selected and "selected" or tostring(tabWhy)
    S.tab = trip.tab
    if selected then
        local expanded, listWhy = A.ExpandList()
        trip.list = expanded and "expanded" or tostring(listWhy)
    end
    return report
end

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
        path = S.path, apiErr = S.apiErr, tab = S.tab, ah = S.ah,
    }
end

EnsureHook()
ns.ShopList = A
