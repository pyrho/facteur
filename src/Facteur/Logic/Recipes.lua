-- Logic/Recipes.lua
-- QM-082: the CLIENT side of recipe orders. A recipe the player tracks in the
-- client's own tracker becomes a group of reagent orders; the group's craft
-- count multiplies every reagent.
--
-- What this client actually answers (client-extracted, not Classic memory):
--
--   C_TradeSkillUI.GetRecipesTracked(isRecraft) -> table<number>
--       the client's own tracked list -- Blizzard's objective tracker builds
--       itself from exactly this (Blizzard_ObjectiveTracker/
--       Blizzard_ProfessionsRecipeTracker.lua:95-96,120). Primary source.
--   C_TradeSkillUI.IsRecipeTracked(recipeID, isRecraft) -> bool
--       the per-recipe flag (Blizzard_ProfessionsRecipeList.lua:56). Fallback
--       filter when GetRecipesTracked is absent.
--   C_TradeSkillUI.GetAllRecipeIDs() -- legacy undocumented global.
--   C_TradeSkillUI.GetRecipeSchematic(recipeSpellID, isRecraft, recipeLevel?)
--       -> CraftingRecipeSchematic (Blizzard_FrameXMLUtil/ProfessionsUtil.lua:50).
--
-- CraftingRecipeSchematic on 16001 (Blizzard_APIDocumentationGenerated/
-- TradeSkillUITypesDocumentation.lua): recipeID, icon, quantityMin,
-- quantityMax, name, recipeType, productQuality?, outputItemID?,
-- reagentSlotSchematics, isRecraft, hasCraftingOperationInfo.
-- **There is no `craftedItemQuantity` on this client** -- the card names that
-- field, so it is honoured FIRST when a schematic carries it (a synthetic
-- fixture, or a future client that renames the field), and the client's own
-- quantityMin/quantityMax is the real authority here. This is why the yield is
-- read, never assumed: a wrong yield turns 4 crafts into half the mats.
--
-- CraftingReagentSlotSchematic: reagents (table<CraftingReagent>), reagentType,
-- variableQuantities, quantityRequired, required, hiddenInCraftingForm, ...
-- `required` is the field Blizzard's own IsReagentSlotRequired reads
-- (ProfessionsUtil.lua:128-130).
--
-- Every call is a pcall (ns.PCall) and "cannot answer" is a first-class
-- result: a group whose schematic cannot be read is `recipe unresolved` and
-- keeps its saved rows. Nothing here guesses, and nothing here writes: this
-- file reads the client, Logic/Orders.lua owns the save.
--
-- Feature flag: ns.Orders.On() (ns.db.flags.orders). While off, nothing is read
-- from C_TradeSkillUI at all -- not even the tracked list (acceptance 9).

local _, ns = ...

local R = {}

-- A tracked list longer than this is not a list of intents; cap the work.
R.MAX_TRACKED = 200
-- How long a tracked-list read stays warm for the page's draws (seconds).
R.TTL = 5
-- The client events that can change the answer. TRADE_SKILL_UPDATE is what the
-- card names; it is NOT in this client's event index (verified: the 13
-- TRADE_SKILL_* events are SHOW, CLOSE, CRAFT_BEGIN, ITEM_UPDATE, LIST_UPDATE,
-- NAME_UPDATE, DETAILS_UPDATE, FAVORITES_CHANGED, DATA_SOURCE_CHANGED,
-- ITEM_CRAFTED_RESULT, DATA_SOURCE_CHANGING, CURRENCY_REWARD_RESULT,
-- CRAFTING_REAGENT_BONUS_TEXT_UPDATED), so registering it is best-effort and
-- LIST_UPDATE does that job here.
R.EVENTS = {
    "PLAYER_ENTERING_WORLD",
    "TRADE_SKILL_SHOW",
    "TRADE_SKILL_CLOSE",
    "TRADE_SKILL_LIST_UPDATE",
    "TRADE_SKILL_UPDATE",       -- named by the card; absent on 16001 (pcall below)
    "TRACKED_RECIPE_UPDATE",    -- payload: recipeID, tracked
}

local S = {
    reads = 0,
    tracked = {},      -- last tracked list (ids)
    cache = {},        -- recipeID -> { sch, why, at, page }
    open = false,      -- is a profession page open right now (events tell us)
    last = nil,        -- the last Read() summary
    lastEvent = nil,
    info = { resolved = 0, unresolved = 0 },
}

local function Epoch()
    local fn = rawget(_G, "time")
    if type(fn) == "function" then
        local ok, t = pcall(fn)
        return (ok and tonumber(t)) or 0
    end
    return 0
end

--- Name of an item id, or "item <id>" when the cache is cold. Never a guess.
local function Name(itemID)
    local id = tonumber(itemID)
    if not id then return "currency" end
    local name = ns.Call({ "C_Item.GetItemInfo" }, id)
    if type(name) == "string" and name ~= "" then return name end
    return "item " .. tostring(math.floor(id))
end

-- ------------------------------------------------------------------ the flag

--- Is the recipe half switched on? It rides QM-080's flag: one switch, one tab.
function R.On()
    local orders = ns.Orders
    if type(orders) == "table" and type(orders.On) == "function" then
        local ok, on = pcall(orders.On)
        return ok and on == true
    end
    local db = type(ns.db) == "table" and ns.db or nil
    return db ~= nil and type(db.flags) == "table" and db.flags.orders == true
end

-- ------------------------------------------------------------- the tracking

--- The client's tracked recipe ids, cheapest source first. Returns
---   ids, answered (bool: did the client answer the tracked question at all),
---   how ("GetRecipesTracked" | "GetAllRecipeIDs" | "none")
local function TrackedIDs()
    local ids, seen = {}, {}
    local answered, how = false, "none"
    -- the client's own list -- the one Blizzard's tracker reads
    local ok, list = ns.PCall("C_TradeSkillUI.GetRecipesTracked", false)
    if ok and type(list) == "table" then
        answered, how = true, "GetRecipesTracked"
        for _, id in ipairs(list) do
            local n = tonumber(id)
            if n and not seen[n] then
                seen[n] = true
                ids[#ids + 1] = math.floor(n)
            end
            if #ids >= R.MAX_TRACKED then break end
        end
    end
    -- fallback: every recipe the client knows, filtered by the tracked flag
    if not answered then
        local okAll, all = ns.PCall("C_TradeSkillUI.GetAllRecipeIDs")
        if okAll and type(all) == "table" then
            how = "GetAllRecipeIDs"
            for _, id in ipairs(all) do
                local n = tonumber(id)
                if n and not seen[n] then
                    local okT, tracked = ns.PCall("C_TradeSkillUI.IsRecipeTracked", n, false)
                    if okT then
                        answered = true
                        if tracked == true then
                            seen[n] = true
                            ids[#ids + 1] = math.floor(n)
                        end
                    end
                end
                if #ids >= R.MAX_TRACKED then break end
            end
        end
    end
    table.sort(ids)
    return ids, answered, how
end

-- ----------------------------------------------------------- the schematic

--- The quantity one slot asks for, per reagent: a variable quantity when the
--- slot publishes one for THIS reagent (Blizzard's own GetQuantityRequired,
--- ProfessionsUtil.lua:17-25), otherwise quantityRequired.
local function QuantityOf(slot, reagent)
    local variable = type(slot.variableQuantities) == "table" and slot.variableQuantities or {}
    for _, v in ipairs(variable) do
        local r = type(v.reagent) == "table" and v.reagent or {}
        if (r.itemID and reagent.itemID and r.itemID == reagent.itemID)
            or (r.currencyID and reagent.currencyID and r.currencyID == reagent.currencyID) then
            local q = tonumber(v.quantity)
            if q then return math.floor(q) end
        end
    end
    return math.floor(tonumber(slot.quantityRequired) or 0)
end

--- Required or optional? `slot.required` when the client states it (the card's
--- rule 1, and what Blizzard's IsReagentSlotRequired reads); otherwise a slot
--- that asks for nothing is not required.
local function IsRequired(slot)
    if type(slot.required) == "boolean" then return slot.required end
    return (tonumber(slot.quantityRequired) or 0) > 0
end

--- What one craft yields. craftedItemQuantity first (the card's field / a
--- fixture), then this client's own quantityMin/quantityMax pair. nil = the
--- schematic did not say, which is `recipe unresolved`, never "1".
local function YieldOf(sch)
    local exact = tonumber(sch.craftedItemQuantity)
    if exact and exact > 0 then
        return math.floor(exact), math.floor(exact), "craftedItemQuantity"
    end
    local lo, hi = tonumber(sch.quantityMin), tonumber(sch.quantityMax)
    lo = (lo and lo > 0) and math.floor(lo) or nil
    hi = (hi and hi > 0) and math.floor(hi) or nil
    if not lo and not hi then return nil, nil, nil end
    lo, hi = lo or hi, hi or lo
    if lo > hi then lo, hi = hi, lo end
    return lo, hi, "quantityMin/Max"
end

--- A CraftingRecipeSchematic in this file's shape. Throws only through pcall
--- (a secret value would); returns nil, why when the client did not answer
--- something the order maths cannot live without.
local function Normalize(id, sch)
    local lo, hi, from = YieldOf(sch)
    if not lo then return nil, "yield unreadable" end
    local out = {
        recipeID = math.floor(id),
        name = (type(sch.name) == "string" and sch.name ~= "") and sch.name or nil,
        outputItemID = tonumber(sch.outputItemID),
        yieldMin = lo, yieldMax = hi, yieldFrom = from,
        slots = {}, required = {}, optional = {},
        signature = "",
    }
    local slots = type(sch.reagentSlotSchematics) == "table" and sch.reagentSlotSchematics or {}
    for index, slot in ipairs(slots) do
        slot = type(slot) == "table" and slot or {}
        local reagents = type(slot.reagents) == "table" and slot.reagents or {}
        local first = reagents[1] or {}
        local row = {
            index = index,
            itemID = tonumber(first.itemID),
            currencyID = tonumber(first.currencyID),
            qty = QuantityOf(slot, first),
            required = IsRequired(slot),
            hidden = slot.hiddenInCraftingForm == true,
            alts = {},
        }
        for i = 2, #reagents do
            local alt = reagents[i]
            local altID = type(alt) == "table" and tonumber(alt.itemID) or nil
            if altID then
                row.alts[#row.alts + 1] = { itemID = math.floor(altID), name = Name(altID) }
            end
        end
        if #row.alts > 0 then
            local names = {}
            for _, alt in ipairs(row.alts) do names[#names + 1] = alt.name end
            row.orText = "or: " .. table.concat(names, ", ")
        end
        -- Required slots only, and a slot the crafting form HIDES is not part
        -- of the craft; a currency reagent has no item row to order.
        if row.required and not row.hidden and row.itemID and row.qty > 0 then
            row.orderable = true
            out.required[#out.required + 1] = row
        else
            row.orderable = false
            row.why = row.hidden and "hidden" or (row.itemID == nil and "currency" or "optional")
            out.optional[#out.optional + 1] = row
        end
        out.slots[#out.slots + 1] = row
    end
    -- one reagent, one stock row: two slots asking for the same item sum, and
    -- the signature is the sorted "id:qty" set the card names
    local agg, order = {}, {}
    for _, row in ipairs(out.required) do
        local a = agg[row.itemID]
        if not a then
            a = { itemID = row.itemID, qty = 0, orText = row.orText }
            agg[row.itemID] = a
            order[#order + 1] = row.itemID
        end
        a.qty = a.qty + row.qty
    end
    table.sort(order)
    local parts = {}
    for _, itemID in ipairs(order) do
        parts[#parts + 1] = ("%d:%d"):format(itemID, agg[itemID].qty)
    end
    out.signature = table.concat(parts, "|")
    out.derived = {}
    for _, itemID in ipairs(order) do out.derived[#out.derived + 1] = agg[itemID] end
    return out
end

--- The schematic for one recipe, cached for the session. `refresh` re-asks the
--- client (what every event read does). Returns schematic | nil, why.
function R.Schematic(recipeID, refresh)
    if not R.On() then return nil, "orders off" end
    local id = tonumber(recipeID)
    if not id then return nil, "no recipe" end
    id = math.floor(id)
    local hit = S.cache[id]
    if hit and not refresh then return hit.sch, hit.why end
    local entry
    local okCall, sch = ns.PCall("C_TradeSkillUI.GetRecipeSchematic", id, false)
    if not okCall then
        entry = { sch = nil, why = "schematic threw", at = Epoch(), page = S.open }
        S.info.unresolved = S.info.unresolved + 1
    elseif type(sch) ~= "table" then
        entry = { sch = nil, why = "no schematic", at = Epoch(), page = S.open }
        S.info.unresolved = S.info.unresolved + 1
    else
        local okN, norm, why = pcall(Normalize, id, sch)
        if okN and norm then
            entry = { sch = norm, why = nil, at = Epoch(), page = S.open }
            S.info.resolved = S.info.resolved + 1
        else
            entry = { sch = nil, why = (okN and why) or "schematic unreadable", at = Epoch(), page = S.open }
            S.info.unresolved = S.info.unresolved + 1
        end
    end
    S.cache[id] = entry
    return entry.sch, entry.why
end

--- The reagent set one craft count asks for, aggregated per item, sorted by id:
---   { { itemID, qty = quantityRequired * crafts, orText }, ... }
function R.Derive(sch, crafts)
    local out = {}
    local n = math.floor(tonumber(crafts) or 0)
    if type(sch) ~= "table" or n <= 0 or type(sch.derived) ~= "table" then return out end
    for _, d in ipairs(sch.derived) do
        out[#out + 1] = { itemID = d.itemID, qty = d.qty * n, orText = d.orText }
    end
    return out
end

--- "4 of the crafted item" -> how many crafts that is. Yield-aware and
--- CONSERVATIVE: the low end of quantityMin/quantityMax, so the player never
--- ends up short of the items they asked to see. nil when the yield is unknown.
function R.CraftsFor(sch, items)
    local n = math.floor(tonumber(items) or 0)
    if type(sch) ~= "table" or n <= 0 then return nil end
    local yield = tonumber(sch.yieldMin)
    if not yield or yield <= 0 then return nil end
    return math.ceil(n / yield)
end

-- --------------------------------------------------------------- the reading

--- Read the client: the tracked list, plus `extra` recipe ids the caller also
--- needs resolved (the ids already ordered). `force` bypasses the TTL.
--- Returns the summary table:
---   { at, ids, answered, how, want, resolved, unresolved, page }
function R.Read(extra, force)
    if not R.On() then
        S.last = { at = Epoch(), ids = {}, answered = false, how = "orders off",
            want = 0, resolved = 0, unresolved = 0, page = S.open }
        S.tracked = {}
        return S.last
    end
    local now = Epoch()
    if not force and S.last and (now - (S.last.at or 0)) < R.TTL then
        -- the tracked list is still warm; only ids this session has never seen
        -- are resolved (a fresh order must not sit at `unresolved` for a TTL)
        for _, id in ipairs(type(extra) == "table" and extra or {}) do
            local n = tonumber(id)
            if n and not S.cache[math.floor(n)] then R.Schematic(n, true) end
        end
        return S.last
    end
    local ids, answered, how = TrackedIDs()
    local want, seen = {}, {}
    for _, id in ipairs(ids) do
        seen[id] = true
        want[#want + 1] = id
    end
    for _, id in ipairs(type(extra) == "table" and extra or {}) do
        local n = tonumber(id)
        if n and not seen[math.floor(n)] then
            seen[math.floor(n)] = true
            want[#want + 1] = math.floor(n)
        end
    end
    local resolved, unresolved = 0, 0
    for _, id in ipairs(want) do
        local sch = R.Schematic(id, true)
        if sch then resolved = resolved + 1 else unresolved = unresolved + 1 end
    end
    S.tracked = ids
    S.reads = S.reads + 1
    S.last = { at = now, ids = ids, answered = answered, how = how,
        want = #want, resolved = resolved, unresolved = unresolved, page = S.open }
    return S.last
end

--- Is one recipe tracked, per the last read? true / false, or nil when the
--- client did not answer (never "not tracked" by omission).
function R.Tracked(recipeID)
    local id = tonumber(recipeID)
    local last = S.last
    if not id or type(last) ~= "table" or not last.answered then return nil end
    for _, tracked in ipairs(last.ids) do
        if tracked == math.floor(id) then return true end
    end
    return false
end

--- Every tracked id from the last read (empty while off / before a read).
function R.Ids()
    local out = {}
    for _, id in ipairs(S.tracked or {}) do out[#out + 1] = id end
    return out
end

--- Is a profession page open? Tracked from the events, not guessed.
function R.PageOpen() return S.open == true end

--- Did the client answer outside an open profession page? This is the question
--- the card asks to settle in the client: the dump says yes / no / partly with
--- the numbers behind it, so one paste answers it.
function R.Answers()
    local last = S.last
    if type(last) ~= "table" then return "not read yet" end
    if not last.answered then return "no - the client did not answer GetRecipesTracked" end
    if last.want == 0 then return "nothing tracked" end
    if last.page then return "read with the profession page open" end
    if last.unresolved == 0 then return "yes" end
    if last.resolved == 0 then return "no" end
    return ("partly (%d of %d)"):format(last.resolved, last.want)
end

--- One line for /fac debug, under the orders line: the tracked count, how the
--- list was read, and whether the schematics answered.
function R.Line()
    if not R.On() then return "recipes: off" end
    local last = S.last
    if type(last) ~= "table" then return "recipes: not read yet" end
    local text = ("recipes: %d tracked (%s), %d readable, %d unresolved, read %s")
        :format(#last.ids, tostring(last.how), last.resolved, last.unresolved,
            last.page and "with the page open" or "with the page closed")
    return text .. "; client answered: " .. R.Answers()
end

--- Read-only session state (the suite and /fac debug read it).
function R.Info()
    local cache = 0
    for _ in pairs(S.cache) do cache = cache + 1 end
    return {
        on = R.On(), reads = S.reads, tracked = #(S.tracked or {}),
        cache = cache, open = S.open, last = S.last, lastEvent = S.lastEvent,
        answers = R.Answers(), line = R.Line(),
        resolved = S.info.resolved, unresolved = S.info.unresolved,
    }
end

-- -------------------------------------------------------------------- events

--- The event body. Separate from the frame so the suite delivers events the way
--- the client does, and so "flag off = no client read" is testable.
function R.OnEvent(event, a, b)
    S.lastEvent = { event = event, a = a, b = b, at = Epoch() }
    if not R.On() then return false end
    if event == "TRADE_SKILL_SHOW" then
        S.open = true
    elseif event == "TRADE_SKILL_CLOSE" or event == "PLAYER_ENTERING_WORLD" then
        S.open = false
    end
    -- the ids already ordered must resolve too: a group whose recipe is no
    -- longer tracked still owes the player its `recipe changed` answer
    local extra = {}
    local orders = ns.Orders
    if type(orders) == "table" and type(orders.RecipeIDs) == "function" then
        local ok, ids = pcall(orders.RecipeIDs)
        if ok and type(ids) == "table" then extra = ids end
    end
    R.Read(extra, true)
    local ui = ns.OrdersUI
    if type(ui) == "table" and type(ui.Draw) == "function" and type(ui.Frame) == "function" then
        pcall(function() if ui.Frame() then ui.Draw() end end)
    end
    return true
end

--- Ask the client for a tracked list now and resolve every schematic.
function R.Refresh()
    local extra = {}
    local orders = ns.Orders
    if type(orders) == "table" and type(orders.RecipeIDs) == "function" then
        local ok, ids = pcall(orders.RecipeIDs)
        if ok and type(ids) == "table" then extra = ids end
    end
    return R.Read(extra, true)
end

local watch = CreateFrame("Frame", "FacteurRecipeWatch")
for _, event in ipairs(R.EVENTS) do
    -- a pcall per event: TRADE_SKILL_UPDATE does not exist on 16001 and must
    -- never stop the handler from being installed
    pcall(watch.RegisterEvent, watch, event)
end
watch:SetScript("OnEvent", function(_, event, a, b) R.OnEvent(event, a, b) end)

ns.Recipes = R
