-- orders-auctionator.lua -- QM-081 evidence: the ORDERS tab writes ONE
-- Auctionator shopping list (`Facteur orders`, Logic/Auctionator.lua).
--
-- Run after harness.lua (it replaces RUN, so it runs on its own):
--   cd tools/harness && node run.js <addonDir> harness.lua orders-auctionator.lua
--
-- What is pinned, section by section:
--   [1] acceptance 1: three open orders over TWO distinct items -> exactly one
--       list named `Facteur orders`, two entries, sorted, and every list the
--       player already had is byte-identical (same records, same order, same
--       items, same isTemporary).
--   [2] acceptance 2: re-running the sync changes NOTHING (idempotent: same
--       records in the same order) and a 4th item lands in its sorted place at
--       the end of the list.
--   [3] acceptance 3: cancelling an order drops its item; cancelling every order
--       removes our list entirely and leaves the player's lists alone.
--   [4] acceptance 4: AUCTIONATOR_SHOPPING_LISTS nil at load -> the sync creates
--       the table and writes one list, no error (the load-order case).
--   [5] acceptance 5: Auctionator absent -> the button is disabled and says
--       `Auctionator not installed`, the sync writes NOTHING (the table is not
--       even created) and the missing-api count does not move.
--   [6] acceptance 6: the copy button yields `Facteur orders^item1^item2`, and
--       Auctionator's documented batch format parses it back to the same list.
--   [7] acceptance 7: an item the client cannot name yet is NOT written; it is
--       reported as `name pending`, and GET_ITEM_INFO_RECEIVED resolves it.
--   [8] the flag: with flags.orders off the module writes nothing at all.
--   [9] fail closed: a saved table that is not { name, items } -> nothing is
--       written, nothing is touched, and the refusal names the record.
--  [10] the UI: label, the honesty sentence, and the EventBus refresh.
--
-- QM-212 (the press makes the list; the Ctrl+C box is the fallback):
--  [11] acceptance 1: three open orders, no record -> ONE press creates it, the
--       chat line reports 3, no copy box, clipboard untouched.
--  [12] acceptance 2: the second press is byte-identical, still says 3, no box.
--  [13] acceptance 3: Orders OFF removes our record (S.last names it); a fixture
--       with two foreign lists proves they are byte-identical afterwards.
--  [14] acceptance 4: zero open orders -> no record, "nothing to buy", no box.
--  [16] acceptance 6: a name the client cannot answer -> no partial write, the
--       fallback carries "names pending" and says there is nothing to copy.
--  [17] acceptance 7: a recording CopyToClipboard stays empty across every press.
--  [18] acceptance 8: /fac debug prints list="Facteur orders" present/absent/why.
--
-- QM-216 (the Auctionator list holds ORDERS only; a keep floor is not an order):
--  [19] acceptance 1: a floor-only row (hold, no order) -> nothing written,
--       Wanted() names 0 and distinct 0, the button reads 0 items.
--  [20] acceptance 2: a real order beside the floor IS written, distinct 1.
--  [21] acceptance 3: a floor row with in-transit units only -> still not written.
--  [22] acceptance 4: 2 orders + 3 floors -> exactly 2 names, sorted, "2 items".
--  [23] acceptance 5: cancelled and filled orders are excluded (unchanged, pinned).
--  [24] acceptance 6: an unanswerable order -> "names pending", no partial write.
--
-- QM-228 (quantities ride the list, and the press takes the whole trip). The
-- worlds for these blocks carry accurate mocks of Auctionator's own source:
-- the v1 shopping-list API, its ListManager, LibStub("LibAHTab-1-0") and the
-- Shopping frame's ListsContainer (see ManagerMock/ApiMock/LibMock/ShopFrame
-- above). The worlds WITHOUT `api`/`lib`/`shop` are the fallback build:
--  [25] acceptance 1: one press writes our list through the API (one term per
--       item, sorted, each carrying its quantity), opens the AH frame, selects
--       the Shopping tab, expands OUR list -- in that call order -- and says it
--       in ONE chat line. A second press is byte-identical and asks the API for
--       no rewrite.
--  [26] acceptance 2: order 20, held 5, 3 in transit -> the term carries 12.
--  [27] acceptance 3: no v1 API -> the table write exactly as before, path=table.
--  [28] acceptance 4: ORDERS off removes our record on BOTH paths (the manager
--       is told first; the table sweep is the proof).
--  [29] acceptance 5: not at an auctioneer -> no ShowUIPanel, no tab call, one
--       chat line, list still refreshed.
--  [30] an API that throws falls back to the table write and /fac debug says
--       why (api="...").
--  [31] no LibAHTab -> the list is still written; one line tells the player to
--       open the Shopping tab himself.
--  (acceptance 6 -- Auctionator absent -> nothing written, copy box, one
--   sentence -- is [5], pinned since QM-212 and unchanged.)
--
-- Mutants this suite is written to kill (tools/harness/mutate-orders-auctionator.py):
--   A  the sync deletes or edits ANOTHER list (the record is found by position,
--      not by our name)
--   B  duplicates accumulate per sync (always insert, never reuse ours)
--   C  the unresolved item written as `item:<id>` (a name that cannot match)
--   D  quantity expressed by repeating the name (five identical rows to buy)
--   E  an error (or a write) when Auctionator is missing
--   H  QM-216: Deficits reads `state = "all"` again, so a keep floor leaks in
--   I  QM-228: the term carries the raw `order` instead of the row's `buy`
--   J  QM-228: the press writes the list but never selects the Shopping tab

unpack = unpack or table.unpack

local out = print
local failures, passes = 0, 0
local function check(name, cond, detail)
    if cond then
        passes = passes + 1
        out("PASS  " .. name)
    else
        failures = failures + 1
        out("FAIL  " .. name .. (detail and ("  :: " .. tostring(detail)) or ""))
    end
end

local function has(text, needle)
    return type(text) == "string" and text:find(needle, 1, true) ~= nil
end

-- --------------------------------------------------------------- the world
local baseline = {}
for k in pairs(_G) do baseline[k] = true end
local originals = {}

local function override(name, value)
    local head, field = name:match("^([^%.]+)%.(.+)$")
    if head then
        local holder = _G[head]
        if type(holder) ~= "table" then holder = {}; _G[head] = holder end
        if originals[name] == nil then originals[name] = { value = holder[field] } end
        holder[field] = value
        return
    end
    if originals[name] == nil then
        originals[name] = { had = rawget(_G, name) ~= nil, value = rawget(_G, name) }
    end
    _G[name] = value
end

local function reset()
    for name, o in pairs(originals) do
        local head, field = name:match("^([^%.]+)%.(.+)$")
        if head then
            if type(_G[head]) == "table" and o.value ~= nil then _G[head][field] = o.value end
        else
            _G[name] = o.had and o.value or nil
        end
    end
    originals = {}
    for k in pairs(_G) do
        if not baseline[k] then _G[k] = nil end
    end
    _G.SlashCmdList = {}
    _G.UISpecialFrames = {}
    _G.FacteurDB = nil
    _G.AUCTIONATOR_SHOPPING_LISTS = nil
end

local frames = {}
local chat = {}
local clipped = {}

local function instrument()
    local base = _G.CreateFrame
    override("CreateFrame", function(kind, name, parent, template)
        local w = base(kind, name, parent, template)
        frames[#frames + 1] = w
        local cfs = w.CreateFontString
        w.CreateFontString = function(self, ...)
            local fs = cfs(self, ...)
            fs.SetTextColor = function(s, r, g, b, a)
                rawset(s, "__col", { tonumber(r) or 1, tonumber(g) or 1, tonumber(b) or 1, tonumber(a) or 1 })
            end
            return fs
        end
        w.SetSize = function(s, ww, hh) rawset(s, "__size", { ww, hh }) end
        w.SetPoint = function(s, ...)
            local pts = rawget(s, "__pts") or {}
            pts[#pts + 1] = { ... }
            rawset(s, "__pts", pts)
        end
        return w
    end)
end

-- QM-086: ONE load funnel (harness.lua's LoadFile). It names a file that
-- throws OR that loads and defines no module, and marks the run failed; the
-- fallback keeps the same contract for a suite run without harness.lua.
local LoadFile = _G.LoadFile or function(file, ns)
    local chunk, err = load(file.code, "@" .. file.name)
    if not chunk then error("LOAD error: " .. file.name .. ": SYNTAX " .. tostring(err), 0) end
    local ok, e = pcall(chunk, "Facteur", ns)
    if not ok then error("LOAD error: " .. file.name .. ": " .. tostring(e), 0) end
    return true
end

local function loadFresh(files)
    local ns = {}
    for _, f in ipairs(files) do LoadFile(f, ns) end
    return ns
end

local ARROW = 2515           -- Sharp Arrow (declared below)
local CLOTH = 2589           -- Linen Cloth (harness fixture)
local HERB = 765             -- Silverleaf (harness fixture)
local UNKNOWN = 99999        -- nothing in the client's item cache

--- The client's item cache: the harness's own items plus Sharp Arrow at a 200
--- stack. `opts.named` adds an id the cache answers only after the event.
local function withArrows(files, opts)
    local real = _G.C_Item and _G.C_Item.GetItemInfo
    override("C_Item.GetItemInfo", function(id)
        id = tonumber(id)
        if id == ARROW then
            return "Sharp Arrow", "|cff9d9d9d|Hitem:2515::::::::::|h[Sharp Arrow]|h|r",
                1, 1, 1, "Projectile", "Arrow", 200, "", "icon", 1, 6, 3, 0, 0, 0, false, ""
        end
        if opts and opts.named then
            for _, pair in ipairs(opts.named) do
                if id == pair[1] then return pair[2], nil, 1, 1, 1, "Misc", "Junk", 1, "", "icon" end
            end
        end
        return real(id)
    end)
end

--- An Auctionator-shaped EventBus, straight off its source
--- (Source/Utilities/EventBusMixin.lua): Fire ERRORS for an unregistered source,
--- so a notify path that forgot RegisterSource fails here exactly as it would in
--- the client. `fired` records what a listener would have seen.
local function Bus()
    local bus = { sources = {}, fired = {} }
    function bus:RegisterSource(src, name) self.sources[src] = name end
    function bus:UnregisterSource(src) self.sources[src] = nil end
    function bus:Fire(src, event, arg)
        if self.sources[src] == nil then
            error("All sources must be registered (" .. tostring(event) .. ")", 0)
        end
        self.fired[#self.fired + 1] = { event = event, arg = arg }
    end
    return bus
end

-- ------------------------------------------------- QM-228: Auctionator's mocks
local log            -- call order: "convert", "create", "ah", "select", "expand"

--- `Auctionator.Shopping.ListManager`, transcribed from
--- Source/Shopping/Mixins/ListManager.lua: it operates on the SAVED table (its
--- getData/setData are the SV global, Source/Variables/Main.lua:224), Create
--- appends `{ name, items = {}, isTemporary = false }`, Delete ASSERTS on a name
--- that is not there, GetByIndex ASSERTS on a missing index.
local function ManagerMock()
    local m = { deleted = {}, created = 0 }
    local function lists()
        local l = rawget(_G, "AUCTIONATOR_SHOPPING_LISTS")
        if type(l) ~= "table" then l = {}; _G.AUCTIONATOR_SHOPPING_LISTS = l end
        return l
    end
    function m:GetIndexForName(name)
        local l = rawget(_G, "AUCTIONATOR_SHOPPING_LISTS")
        if type(l) ~= "table" then return nil end
        for i = 1, #l do if l[i].name == name then return i end end
        return nil
    end
    function m:GetCount()
        local l = rawget(_G, "AUCTIONATOR_SHOPPING_LISTS")
        return type(l) == "table" and #l or 0
    end
    function m:Create(name)
        assert(type(name) == "string")
        local l = lists()
        l[#l + 1] = { name = name, items = {}, isTemporary = false }
        -- ListManagerMixin:Create ends with self:Sort(): lowercased name, the
        -- exact spelling as the tie-break. Our record therefore lands at its
        -- alphabetical place, not at the end.
        table.sort(l, function(left, right)
            local ll, lr = tostring(left.name):lower(), tostring(right.name):lower()
            if ll == lr then return left.name < right.name end
            return ll < lr
        end)
        self.created = self.created + 1
    end
    function m:Delete(name)
        local i = self:GetIndexForName(name)
        assert(i ~= nil, "List doesn't exist")
        table.remove(lists(), i)
        self.deleted[#self.deleted + 1] = name
    end
    function m:GetByIndex(i)
        local rec = lists()[i]
        assert(rec, "List index doesn't exist")
        return { GetName = function() return rec.name end, rec = rec }
    end
    function m:GetByName(name)
        local i = self:GetIndexForName(name)
        if not i then return nil end
        return self:GetByIndex(i)
    end
    return m
end

--- `Auctionator.API.v1`'s two shopping-list functions, transcribed from
--- Source/API/v1/ShoppingLists.lua: ConvertToSearchString builds the 14-field
--- term string (field 14 = quantity) and REFUSES a bad caller/term;
--- CreateShoppingList deletes the same-named list, creates it, appends the terms
--- and fires ListImportFinished through the EventBus.
local function ApiMock(manager, bus)
    local api = { calls = {}, throw = false }
    local v1 = {}

    function v1.ConvertToSearchString(callerID, term)
        api.calls[#api.calls + 1] = { fn = "ConvertToSearchString", caller = callerID, term = term }
        log[#log + 1] = "convert"
        if type(callerID) ~= "string" or callerID == "" then
            error("Invalid callerID. Use the name of your add-on.", 0)
        end
        if type(term) ~= "table" or type(term.searchString) ~= "string" then
            error("Usage Auctionator.API.v1.ConvertToSearchString(table)", 0)
        end
        local query = term.isExact and ('"' .. term.searchString .. '"') or term.searchString
        return table.concat({
            query, term.categoryKey or "", "", "", "", "", "", "", "", "", "",
            tostring(term.tier or "#"), "",
            tostring(term.quantity ~= 0 and term.quantity or ""),
        }, ";")
    end

    function v1.CreateShoppingList(callerID, name, searchStrings)
        api.calls[#api.calls + 1] = { fn = "CreateShoppingList", caller = callerID,
            name = name, terms = searchStrings }
        log[#log + 1] = "create"
        if type(callerID) ~= "string" or callerID == "" then
            error("Invalid callerID. Use the name of your add-on.", 0)
        end
        if type(name) ~= "string" or type(searchStrings) ~= "table" then
            error("Usage Auctionator.API.v1.CreateShoppingList(string, string, string[])", 0)
        end
        if api.throw then error("mutant/API exploded", 0) end
        if manager:GetIndexForName(name) then manager:Delete(name) end
        manager:Create(name)
        local rec = manager:GetByName(name).rec
        for i = 1, #searchStrings do rec.items[i] = searchStrings[i] end
        if bus then
            bus:RegisterSource(v1.CreateShoppingList, "Auctionator.API.v1.CreateShoppingList")
            bus:Fire(v1.CreateShoppingList, "shopping list import finished", name)
            bus:UnregisterSource(v1.CreateShoppingList)
        end
    end

    api.v1 = v1
    return api
end

--- LibStub("LibAHTab-1-0") as installed (Libs_ModernAH/LibAHTab/LibAHTab.lua):
--- an id exists only after CreateTab, SetSelected ERRORS on an unknown id, and
--- the selection is recorded here.
local function LibMock()
    local lib = { selected = nil, ids = { ["AuctionatorTabs_Shopping"] = true } }
    function lib:DoesIDExist(tabID)
        assert(type(tabID) == "string", "tabID should be a string")
        return self.ids[tabID] ~= nil
    end
    function lib:SetSelected(tabID)
        assert(type(tabID) == "string", "tabID should be a string")
        if not self:DoesIDExist(tabID) then error("Tab doesn't exist", 0) end
        self.selected = tabID
        log[#log + 1] = "select"
    end
    local stub = {}
    function stub:GetLibrary(name)
        if name == "LibAHTab-1-0" then return lib end
        return nil
    end
    return lib, stub
end

--- AuctionatorShoppingFrame, as far as the press touches it: its ListsContainer
--- takes a list object and expands it (Source/Tabs/Shopping/Mixins/
--- ListsContainer.lua:65 ExpandList).
local function ShopFrame()
    local frame = { expanded = nil }
    frame.ListsContainer = {
        ExpandList = function(_, list)
            frame.expanded = type(list) == "table" and list.GetName and list:GetName() or nil
            log[#log + 1] = "expand"
        end,
    }
    return frame
end

--- The Blizzard AH frame, as far as the press touches it: IsShown, and Show via
--- the bootstrap's ShowUIPanel (Blizzard_AuctionHouseUI_Bootstrap.lua:7).
local function AhFrame(shown)
    local frame = { shown = shown == true, showCalls = 0 }
    function frame:IsShown() return self.shown end
    function frame:Show() self.showCalls = self.showCalls + 1; self.shown = true end
    return frame
end

--- One world. `opts`:
---   flag    ns.db.flags.orders before the load (nil = off)
---   stock   ns.db.stock rows (the orders)
---   lists   AUCTIONATOR_SHOPPING_LISTS as saved (nil = never written)
---   auc     Auctionator's globals are present ("loaded")
---   exists  the client knows the addon but its globals are not up yet
---   named   { {id, name}, ... } the item cache can answer
---   bank    the bank alt (default Coppegate)
---   api     (QM-228) the v1 shopping-list API + its ListManager are reachable
---   lib     (QM-228) LibStub("LibAHTab-1-0") is there, Shopping tab registered
---   shop    (QM-228) AuctionatorShoppingFrame with a ListsContainer
---   ah      (QM-228) nil = no AH frame at all; "open" = frame shown;
---           "closed" = at an auctioneer, frame closed; "far" = not at one
local function world(files, opts)
    opts = opts or {}
    reset()
    frames = {}
    chat = {}
    clipped = {}
    log = {}
    instrument()
    override("C_ChatInfo", { Print = function(t) chat[#chat + 1] = tostring(t) end })
    override("CopyToClipboard", function(text) clipped[#clipped + 1] = tostring(text); return true end)
    withArrows(files, opts)

    if opts.exists then
        override("C_AddOns", {
            DoesAddOnExist = function(name) return name == "Auctionator" end,
            IsAddOnLoaded = function(name) return false end,
            GetAddOnMetadata = function(name, key)
                if name == "Auctionator" and key == "Version" then return "357" end
                return nil
            end,
        })
    end
    if opts.auc then
        local bus = Bus()
        override("AUCTIONATOR_SHOPPING_LISTS", opts.lists)
        _G.Auctionator = {
            Shopping = {
                Events = {
                    ListMetaChange = "shopping list meta change",
                    ListItemChange = "shopping list item change",
                    ListImportFinished = "shopping list import finished",
                },
            },
            EventBus = bus,
        }
        _G.__bus = bus
    end

    -- QM-228: the v1 API and the ListManager it writes through, transcribed from
    -- Auctionator's own source; and the tab library + Shopping frame the press
    -- drives. Each records what it was asked, in `log`, in call order.
    if opts.api then
        local manager = ManagerMock()
        _G.Auctionator.Shopping.ListManager = manager
        local api = ApiMock(manager, _G.__bus)
        _G.Auctionator.API = { v1 = api.v1 }
        _G.__api, _G.__manager = api, manager
    end
    if opts.lib then
        local lib, stub = LibMock()
        override("LibStub", stub)
        _G.__lib = lib
    end
    if opts.shop then
        _G.AuctionatorShoppingFrame = ShopFrame()
        _G.__shopframe = _G.AuctionatorShoppingFrame
    end
    if opts.ah then
        local frame = AhFrame(opts.ah == "open")
        override("AuctionHouseFrame", frame)
        _G.__ah = frame
        override("ShowUIPanel", function(f)
            _G.__shown = (_G.__shown or 0) + 1
            if type(f) == "table" then f.shown = true end
            log[#log + 1] = "ah"
            return true
        end)
        override("Enum.PlayerInteractionType", { Auctioneer = 5 })
        local near = opts.ah ~= "far"
        override("C_PlayerInteractionManager", {
            IsInteractingWithNpcOfType = function(kind) return near and kind == 5 end,
        })
    end

    local db = { flags = opts.flag and { orders = true } or nil }
    if opts.stock then db.stock = opts.stock end
    _G.FacteurDB = db

    local ns = loadFresh(files)
    ns.db.roles = { bank = opts.bank or "Coppegate" }
    ns.db.known = { Nocturne = true, Coppegate = true }
    return ns
end

-- ------------------------------------------------------------------ readers
local function kids(w) return rawget(w, "__children") or {} end
local function walk(w, fn)
    fn(w)
    for _, k in ipairs(kids(w)) do walk(k, fn) end
end
local function findButton(root, pred)
    local found
    walk(root, function(w)
        if not found and rawget(w, "__kind") == "Button" and pred(w) then found = w end
    end)
    return found
end
local function labelOf(w)
    return w.label and w.label.GetText and w.label:GetText()
end
--- QM-212: the button names the LIST now (`FACTEUR ORDERS · N items`), so the
--- lookup matches that label -- and the absent case's own sentence -- not the
--- word "auctionator" it used to start with.
local function aucButton(ns)
    local page = ns.OrdersUI.Frame()
    if not page then return nil end
    return findButton(page, function(w)
        local t = labelOf(w)
        if type(t) ~= "string" then return false end
        return t:find("ACTEUR ORDERS", 1, true) ~= nil
            or t:lower():find("auctionator not installed", 1, true) ~= nil
    end)
end

--- Every list as SAVED, one string: order, names, items, isTemporary. Two equal
--- strings = the player's saved table is byte-identical.
local function Serialize(lists)
    if type(lists) ~= "table" then return "<none>" end
    local parts = {}
    for i = 1, #lists do
        local rec = lists[i]
        local items = {}
        local recItems = type(rec) == "table" and rec.items or nil
        if type(recItems) == "table" then
            for j = 1, #recItems do items[j] = tostring(recItems[j]) end
        end
        parts[#parts + 1] = ("%s{%s}[%s]%s"):format(
            tostring(type(rec) == "table" and rec.name or rec),
            tostring(type(recItems) == "table" and #recItems or "-"),
            table.concat(items, ","),
            tostring(type(rec) == "table" and rec.isTemporary))
    end
    return table.concat(parts, "|")
end

--- Our record as a reader of the SAVED table sees it, or nil.
local function Ours(lists)
    if type(lists) ~= "table" then return nil end
    for i = 1, #lists do
        if type(lists[i]) == "table" and lists[i].name == "Facteur orders" then return lists[i], i end
    end
    return nil
end
local function Items(lists)
    local rec = Ours(lists)
    if not rec then return {} end
    return rec.items
end
--- How many records carry our name: 1 is the invariant, 2+ is the duplicate bug.
local function CountOurs(lists)
    local n = 0
    if type(lists) ~= "table" then return n end
    for i = 1, #lists do
        if type(lists[i]) == "table" and lists[i].name == "Facteur orders" then n = n + 1 end
    end
    return n
end
local function Joined(items) return table.concat(items or {}, "^") end

--- Every record EXCEPT ours, serialized in order: the "player's lists are
--- byte-identical" comparison, where our record may sit anywhere in the array.
local function Others(lists)
    local keep = {}
    if type(lists) == "table" then
        for i = 1, #lists do
            if type(lists[i]) == "table" and lists[i].name ~= "Facteur orders" then
                keep[#keep + 1] = lists[i]
            end
        end
    end
    return Serialize(keep)
end

--- The player's pre-existing lists: two, deliberately unsorted on the items so a
--- rewrite would show.
local function fixtureLists()
    return {
        { name = "My mats", items = { "Silverleaf", "Copper Ore" }, isTemporary = false },
        { name = "Zeta", items = { "Linen Cloth" }, isTemporary = false },
    }
end

--- Auctionator.Shopping.Lists.BatchImportFromString's own behaviour, as
--- installed (Source/Shopping/ImportExport.lua): the first field is the list
--- name, every other field one item.
local function ImportBatch(text)
    text = tostring(text or "")
    local name, rest = text:match("^([^%^]*)(.*)$")
    local items = {}
    for item in (rest or ""):gmatch("%^([^%^]*)") do items[#items + 1] = item end
    return name, items
end

local function order(ns, toon, item, qty)
    return ns.Orders.Add(toon or "Nocturne", item, qty)
end

-- ===========================================================================
local function run(files)
    -- ============================================ [1] acceptance 1: one list
    do
        local before = fixtureLists()
        local ns = world(files, { flag = true, auc = true, exists = true, lists = before })
        ns.Main:Toggle()
        local snapshot = Serialize(_G.AUCTIONATOR_SHOPPING_LISTS)

        order(ns, "Nocturne", ARROW, 500)
        order(ns, "Nocturne", CLOTH, 10)
        order(ns, "Coppegate", ARROW, 200)        -- same item, another toon

        local lists = _G.AUCTIONATOR_SHOPPING_LISTS
        check("[1] the saved table is an array of records",
            type(lists) == "table" and #lists == 3, type(lists) == "table" and #lists)
        local ours, at = Ours(lists)
        check("[1] exactly ONE list is named 'Facteur orders'", ours ~= nil, tostring(ours))
        check("[1] ...and it is the only one we own",
            type(ours) == "table" and #Items(lists) == 2, Joined(Items(lists)))
        check("[1] two DISTINCT items, one entry each (three orders)",
            Joined(Items(lists)) == "Linen Cloth^Sharp Arrow", Joined(Items(lists)))
        check("[1] ...sorted by name (Auctionator's own rule)",
            Items(lists)[1] == "Linen Cloth" and Items(lists)[2] == "Sharp Arrow")
        check("[1] the record sits at its sorted position (before 'My mats')", at == 1, at)
        check("[1] ...and is a permanent list (Auctionator prunes temporary ones)",
            ours and ours.isTemporary == false, ours and tostring(ours.isTemporary))

        -- the player's lists: byte-identical (records, order, items, temporary)
        local mine = Serialize(lists)
        local others = mine:gsub("Facteur orders{[^}]*}%[[^%]]*%][^|]*|", "", 1)
        check("[1] the player's other lists are byte-identical",
            others == snapshot, others .. " vs " .. snapshot)
    end

    -- ================================= [2] acceptance 2: idempotent + sorted
    do
        local ns = world(files, { flag = true, auc = true, exists = true, lists = fixtureLists() })
        ns.Main:Toggle()
        order(ns, "Nocturne", CLOTH, 10)
        order(ns, "Nocturne", ARROW, 500)
        local lists = _G.AUCTIONATOR_SHOPPING_LISTS
        local once = Serialize(lists)
        local info = ns.ShopList.Info()
        local writesBefore = info.writes

        local r2 = ns.ShopList.Sync()
        local r3 = ns.ShopList.Sync()
        check("[2] a second sync changes nothing (same records, same order)",
            Serialize(_G.AUCTIONATOR_SHOPPING_LISTS) == once,
            Serialize(_G.AUCTIONATOR_SHOPPING_LISTS))
        check("[2] ...and reports no write", r2.wrote == false and r3.wrote == false,
            tostring(r2.wrote) .. "/" .. tostring(r3.wrote))
        check("[2] ...and neither does the write counter move",
            ns.ShopList.Info().writes == writesBefore,
            ns.ShopList.Info().writes .. " vs " .. writesBefore)
        check("[2] still ONE list after three syncs", #_G.AUCTIONATOR_SHOPPING_LISTS == 3,
            #_G.AUCTIONATOR_SHOPPING_LISTS)
        check("[2] exactly one record named 'Facteur orders' (no duplicates per sync)",
            CountOurs(_G.AUCTIONATOR_SHOPPING_LISTS) == 1,
            CountOurs(_G.AUCTIONATOR_SHOPPING_LISTS))
        check("[2] still two entries", #Items(_G.AUCTIONATOR_SHOPPING_LISTS) == 2,
            Joined(Items(_G.AUCTIONATOR_SHOPPING_LISTS)))

        -- a 4th item sorts to the END of the list
        order(ns, "Nocturne", HERB, 100)
        local items = Items(_G.AUCTIONATOR_SHOPPING_LISTS)
        check("[2] the 4th item is appended at the end of the sorted set",
            #items == 3 and items[3] == "Silverleaf", Joined(items))
        check("[2] ...and the whole list is still sorted",
            Joined(items) == "Linen Cloth^Sharp Arrow^Silverleaf", Joined(items))
    end

    -- ========================================== [3] acceptance 3: cancel
    do
        local ns = world(files, { flag = true, auc = true, exists = true, lists = fixtureLists() })
        ns.Main:Toggle()
        order(ns, "Nocturne", ARROW, 500)
        order(ns, "Nocturne", CLOTH, 10)
        order(ns, "Nocturne", HERB, 100)
        check("[3] three items are listed", #Items(_G.AUCTIONATOR_SHOPPING_LISTS) == 3,
            Joined(Items(_G.AUCTIONATOR_SHOPPING_LISTS)))

        ns.Orders.Cancel("Nocturne", CLOTH)
        check("[3] a cancelled order's item leaves the list",
            Joined(Items(_G.AUCTIONATOR_SHOPPING_LISTS)) == "Sharp Arrow^Silverleaf",
            Joined(Items(_G.AUCTIONATOR_SHOPPING_LISTS)))
        check("[3] ...and only that item leaves", #Items(_G.AUCTIONATOR_SHOPPING_LISTS) == 2)

        ns.Orders.Cancel("Nocturne", ARROW)
        ns.Orders.Cancel("Nocturne", HERB)
        local lists = _G.AUCTIONATOR_SHOPPING_LISTS
        check("[3] with no open order the list is GONE", Ours(lists) == nil,
            Serialize(lists))
        check("[3] ...and the player's lists remain, byte-identical",
            Serialize(lists) == Serialize(fixtureLists()), Serialize(lists))
    end

    -- ========== [3] a bag reading that FILLS an order is an order change too
    do
        local ns = world(files, { flag = true, auc = true, exists = true, lists = fixtureLists() })
        ns.Main:Toggle()
        order(ns, "Nocturne", ARROW, 500)
        check("[3] the item is listed while the order is open",
            Joined(Items(_G.AUCTIONATOR_SHOPPING_LISTS)) == "Sharp Arrow",
            Joined(Items(_G.AUCTIONATOR_SHOPPING_LISTS)))
        -- the destination logs in with the whole order in its bags: Observe is
        -- what turns "requested" into "filled", and it must refresh the list
        ns.Orders.Observe({ { entry = { itemID = ARROW, count = 500 } } }, "Nocturne", 1000)
        local row = ns.Orders.Deficits(nil, { state = "all" })[1]
        check("[3] the reading fills the order", row and row.state == "filled",
            row and row.state)
        check("[3] ...and a filled order leaves the list (no click involved)",
            Ours(_G.AUCTIONATOR_SHOPPING_LISTS) == nil, Serialize(_G.AUCTIONATOR_SHOPPING_LISTS))
    end

    -- ====================== [4] acceptance 4: the table does not exist yet
    do
        -- Auctionator is installed but has not initialised its saved variables
        -- (the load-order case the card calls out): no globals, no table.
        local ns = world(files, { flag = true, exists = true, lists = nil })
        check("[4] the saved table starts nil", _G.AUCTIONATOR_SHOPPING_LISTS == nil)
        ns.Main:Toggle()
        local ok, err = pcall(order, ns, "Nocturne", ARROW, 500)
        check("[4] adding an order does not error", ok, err)
        local lists = _G.AUCTIONATOR_SHOPPING_LISTS
        check("[4] the sync CREATES the saved table", type(lists) == "table", type(lists))
        check("[4] ...with one list named 'Facteur orders'",
            type(lists) == "table" and #lists == 1 and lists[1].name == "Facteur orders",
            Serialize(lists))
        check("[4] ...holding the one item", Joined(Items(lists)) == "Sharp Arrow", Joined(Items(lists)))
        check("[4] no error reached the client", ns.CallStats().errors == 0, ns.CallStats().errors)
    end

    -- ============================ [5] acceptance 5: Auctionator is absent
    do
        local ns = world(files, { flag = true, lists = nil })
        ns.Main:Toggle()
        -- QM-247: the copy box is a child of the ORDERS page, so the page has to
        -- be the one on screen for "is it up" to mean anything (the stub's
        -- IsShown now walks the parent chain, as the client's does).
        ns.Tabs.Select("orders")
        local missingBefore = ns.CallStats().missing
        local ok, err = pcall(order, ns, "Nocturne", ARROW, 500)
        check("[5] adding an order does not error without Auctionator", ok, err)
        check("[5] the sync wrote nothing", _G.AUCTIONATOR_SHOPPING_LISTS == nil,
            Serialize(_G.AUCTIONATOR_SHOPPING_LISTS))
        check("[5] ...and created no table for an addon that is not installed",
            rawget(_G, "AUCTIONATOR_SHOPPING_LISTS") == nil)

        local info = ns.OrdersUI.Info()
        check("[5] the button says 'Auctionator not installed'",
            info.auc == "Auctionator not installed", tostring(info.auc))
        -- QM-212: it stays PRESSABLE -- the press is the copy fallback now
        check("[5] ...and stays pressable (the press has the batch string to give)",
            info.aucEnabled == true, tostring(info.aucEnabled))

        -- QM-212: a press with Auctionator absent is the COPY FALLBACK -- nothing
        -- is written, the box carries the batch string, and the chat line names
        -- the module's own reason.
        local said = #chat
        local btn = aucButton(ns)
        local clicked = btn and pcall(btn.Click, btn)
        local ui = ns.OrdersUI.Info()
        check("[5] clicking with Auctionator absent falls back to the copy box",
            clicked and ui.copy == true and ui.copyText == "Facteur orders^Sharp Arrow",
            tostring(clicked) .. " :: copy=" .. tostring(ui.copy)
                .. " text=" .. tostring(ui.copyText))
        check("[5] ...and the chat line carries the module's reason",
            #chat > said and has(chat[#chat], "Auctionator not installed"), tostring(chat[#chat]))
        check("[5] ...and still nothing was written and no table created",
            rawget(_G, "AUCTIONATOR_SHOPPING_LISTS") == nil)
        check("[5] ...and the clipboard was never called", #clipped == 0, tostring(#clipped))
        check("[5] the missing-api count did not move",
            ns.CallStats().missing == missingBefore,
            ns.CallStats().missing .. " vs " .. missingBefore)
        check("[5] no error was recorded either", ns.CallStats().errors == 0, ns.CallStats().errors)
    end

    -- ===================== [6] acceptance 6: the copyable batch string
    do
        local ns = world(files, { flag = true, auc = true, exists = true, lists = fixtureLists() })
        ns.Main:Toggle()
        ns.Tabs.Select("orders")     -- QM-247: the box lives ON that page
        order(ns, "Nocturne", ARROW, 500)
        order(ns, "Nocturne", CLOTH, 10)
        local text = ns.ShopList.String()
        check("[6] the string is 'Facteur orders^item^item' in sorted order",
            text == "Facteur orders^Linen Cloth^Sharp Arrow", text)

        -- Auctionator's own parser takes it back to the same list
        local name, items = ImportBatch(text)
        check("[6] their batch parser reads the list name", name == "Facteur orders", name)
        check("[6] ...and the same items, in the same order",
            Joined(items) == Joined(Items(_G.AUCTIONATOR_SHOPPING_LISTS)),
            Joined(items))

        -- QM-212: the press makes the LIST and says so; the batch-string box is
        -- the FALLBACK. The box itself is still the manual path, so it is opened
        -- here directly -- every box guarantee the old card pinned stays pinned.
        local btn = aucButton(ns)
        check("[6] the button exists", type(btn) == "table")
        local okOpen = ns.OrdersUI.CopyOpen(text)
        local info = ns.OrdersUI.Info()
        check("[6] the copy box opens with the batch string",
            okOpen == true and info.copy == true,
            tostring(okOpen) .. " :: copy=" .. tostring(info.copy))
        check("[6] ...holding exactly the batch string", info.copyText == text, tostring(info.copyText))
        local focused, highlighted
        walk(ns.OrdersUI.Frame(), function(w)
            if rawget(w, "__kind") == "EditBox" and w:GetText() == text then
                focused, highlighted = w:HasFocus(), rawget(w, "__highlighted")
            end
        end)
        check("[6] ...focused, with THAT text selected (Ctrl+C takes it)",
            focused == true and highlighted == text, tostring(focused) .. " :: " .. tostring(highlighted))
        check("[6] ...and the restricted clipboard call is NEVER made", #clipped == 0, tostring(#clipped))

        -- a refusing client changes nothing: the call is not made, so there is nothing to refuse
        -- (and the press is the list refresh now, QM-212 -- it never touches the clipboard)
        override("CopyToClipboard", function() error("ADDON_ACTION_FORBIDDEN", 0) end)
        local okAgain = pcall(btn.Click, btn)
        check("[6] ...a clipboard that THROWS cannot break the press either",
            okAgain and #clipped == 0, tostring(okAgain) .. " :: " .. tostring(#clipped))

        -- typing into the box puts the list back, selected: it is a text to take, not a field to edit
        local boxW
        walk(ns.OrdersUI.Frame(), function(w)
            if rawget(w, "__kind") == "EditBox" and w:GetText() == text then boxW = w end
        end)
        if boxW then
            boxW:SetText("garbage")
            local cb = rawget(boxW, "__scripts").OnTextChanged
            if cb then pcall(cb, boxW, true) end
            check("[6] ...typing into it restores the list", boxW:GetText() == text, boxW:GetText())
        else
            check("[6] ...typing into it restores the list", false, "no copy box found")
        end

        -- closing it, and the + ORDER popup taking the corner, both clear the copy popup
        ns.OrdersUI.CopyClose()
        check("[6] ...CLOSE hides it", ns.OrdersUI.Info().copy == false)
        ns.OrdersUI.CopyOpen(text)
        ns.OrdersUI.AddOpen()
        check("[6] ...opening + ORDER closes it (they share the corner)",
            ns.OrdersUI.Info().copy == false and ns.OrdersUI.Info().add == true)
        ns.OrdersUI.AddClose()

        -- /fac orders list prints the same string
        local slash = _G.SlashCmdList and _G.SlashCmdList["FACTEUR"]
        check("[6] /fac is bound", type(slash) == "function")
        if type(slash) == "function" then
            local said = #chat
            pcall(slash, "orders list")
            local printed
            for i = said + 1, #chat do
                if has(chat[i], "Facteur orders^") then printed = chat[i] end
            end
            check("[6] /fac orders list prints the same string",
                printed ~= nil and has(printed, text), printed)
        end

        -- nothing open (LAST in this block: it cancels the orders the checks above read): no popup,
        -- and the honest sentence -- QM-212: the list was REMOVED, not "copied"
        for _, r in ipairs({ { "Nocturne", ARROW }, { "Nocturne", CLOTH } }) do
            pcall(ns.Orders.Cancel, r[1], r[2])
        end
        local before = #chat
        pcall(btn.Click, btn)
        check("[6] ...with no open order there is no popup", ns.OrdersUI.Info().copy == false)
        check("[6] ...and it says there is nothing to buy",
            #chat > before and has(chat[#chat], "nothing to buy"), tostring(chat[#chat]))
    end

    -- ==================== [7] acceptance 7: a name the client cannot answer
    do
        local ns = world(files, { flag = true, auc = true, exists = true, lists = fixtureLists() })
        ns.Main:Toggle()
        order(ns, "Nocturne", ARROW, 500)
        order(ns, "Nocturne", UNKNOWN, 3)
        local lists = _G.AUCTIONATOR_SHOPPING_LISTS
        check("[7] the unresolved item is NOT written into the list",
            Joined(Items(lists)) == "Sharp Arrow", Joined(Items(lists)))
        check("[7] ...no 'item:<id>' row anywhere in the saved table",
            not has(Serialize(lists), "item:"), Serialize(lists))
        local info = ns.ShopList.Info()
        check("[7] the module reports it as pending",
            #info.pending == 1 and info.pending[1] == UNKNOWN, #info.pending)
        ns.OrdersUI.Draw()
        local ui = ns.OrdersUI.Info()
        check("[7] the button says '1 name pending'", has(ui.auc, "1 name pending"), ui.auc)

        -- the client learns the name: GET_ITEM_INFO_RECEIVED must retry
        local previousInfo = _G.C_Item.GetItemInfo
        override("C_Item.GetItemInfo", function(id)
            if tonumber(id) == UNKNOWN then
                return "Mystery Relic", nil, 1, 1, 1, "Misc", "Junk", 1, "", "icon"
            end
            return previousInfo(id)
        end)
        local hook = _G.FacteurOrdersAuctionator
        check("[7] the sync hook frame is registered", type(hook) == "table")
        local onEvent = hook and hook.__scripts and hook.__scripts.OnEvent
        check("[7] ...with an OnEvent handler", type(onEvent) == "function")
        pcall(onEvent, hook, "GET_ITEM_INFO_RECEIVED", UNKNOWN, true)
        check("[7] the event resolves the row: it is written with its real name",
            Joined(Items(_G.AUCTIONATOR_SHOPPING_LISTS)) == "Mystery Relic^Sharp Arrow",
            Joined(Items(_G.AUCTIONATOR_SHOPPING_LISTS)))
        check("[7] ...and nothing is pending any more",
            #ns.ShopList.Info().pending == 0, #ns.ShopList.Info().pending)

        -- an event for an item we do not care about must not touch the list
        local before = Serialize(_G.AUCTIONATOR_SHOPPING_LISTS)
        pcall(onEvent, hook, "GET_ITEM_INFO_RECEIVED", 424242, true)
        check("[7] an unrelated item's event leaves the list alone",
            Serialize(_G.AUCTIONATOR_SHOPPING_LISTS) == before)
    end

    -- ===================================== [8] the flag: off = nothing
    do
        local before = Serialize(fixtureLists())
        local ns = world(files, { flag = nil, auc = true, exists = true, lists = fixtureLists() })
        ns.Main:Toggle()
        ns.db.stock = { nocturne = { [tostring(ARROW)] = { order = 500, toon = "Nocturne" } } }
        local report = ns.ShopList.Sync()
        check("[8] with the flag off the sync answers 'orders off'",
            report and report.why == "orders off", report and report.why)
        check("[8] ...and writes nothing at all",
            Serialize(_G.AUCTIONATOR_SHOPPING_LISTS) == before, Serialize(_G.AUCTIONATOR_SHOPPING_LISTS))
        check("[8] ...and the write counter stays 0", ns.ShopList.Info().writes == 0,
            ns.ShopList.Info().writes)
    end

    -- ================================ [9] a shape we do not understand
    do
        local weird = { { name = "Weird", items = "not a list" } }
        local before = Serialize(weird)
        local ns = world(files, { flag = true, auc = true, exists = true, lists = weird })
        ns.Main:Toggle()
        order(ns, "Nocturne", ARROW, 500)
        check("[9] an unknown record shape writes NOTHING",
            Serialize(_G.AUCTIONATOR_SHOPPING_LISTS) == before,
            Serialize(_G.AUCTIONATOR_SHOPPING_LISTS))
        check("[9] ...the refusal is counted", ns.ShopList.Info().fails >= 1,
            ns.ShopList.Info().fails)
        check("[9] ...and it names the record",
            has(ns.ShopList.Info().why, "record #1"), ns.ShopList.Info().why)
        check("[9] no partial list was created", Ours(_G.AUCTIONATOR_SHOPPING_LISTS) == nil)
        -- the refusal is not silent: the player gets ONE line, not one per scan
        local said = 0
        for _, line in ipairs(chat) do
            if has(line, "nothing was saved") then said = said + 1 end
        end
        check("[9] ...and the player is told once", said == 1, said)
    end

    -- ============================== [10] the UI and the EventBus refresh
    do
        local ns = world(files, { flag = true, auc = true, exists = true, lists = fixtureLists() })
        ns.Main:Toggle()
        ns.Tabs.Select("orders")
        order(ns, "Nocturne", ARROW, 500)
        order(ns, "Nocturne", CLOTH, 10)
        ns.OrdersUI.Draw()
        local ui = ns.OrdersUI.Info()
        check("[10] the button names the LIST it writes",
            ui.auc == "FACTEUR ORDERS \194\183 2 items", ui.auc)
        check("[10] ...and is enabled", ui.aucEnabled == true, tostring(ui.aucEnabled))
        check("[10] the honesty sentence names the limit",
            has(ns.ShopList.TIP, "one line per open order")
                and has(ns.ShopList.TIP, "still to buy") and has(ns.ShopList.TIP, "no prices"),
            ns.ShopList.TIP)
        local btn = aucButton(ns)
        local tipLines = {}
        override("GameTooltip.AddLine", function(_, text)
            tipLines[#tipLines + 1] = tostring(text)
        end)
        check("[10] the tooltip draws without error",
            btn and ns.OrdersUI.AuctionatorTip(btn) == true)
        -- QM-212: the tooltip says a click MAKES the list, not that it copies
        local joined = table.concat(tipLines, " | ")
        check("[10] the tooltip names the list, what it holds and what a click does",
            has(joined, "Facteur orders") and has(joined, "one line per open order")
                and has(joined, "Click: write the list and open Auctionator's Shopping tab"),
            joined)
        check("[10] ...and says nothing about Ctrl+C", not has(joined, "Ctrl+C"), joined)

        -- Auctionator's open Shopping tab refreshes off its EventBus
        local bus = _G.__bus
        check("[10] an item change and a meta change were fired",
            #bus.fired >= 2
            and bus.fired[1].event == "shopping list item change"
            and bus.fired[2].event == "shopping list meta change",
            #bus.fired)
        check("[10] ...both naming our list",
            bus.fired[1].arg == "Facteur orders" and bus.fired[2].arg == "Facteur orders",
            tostring(bus.fired[1].arg))
        check("[10] ...and our event source was released again",
            next(bus.sources) == nil)

        -- the label follows the model on the same draw
        ns.Orders.Cancel("Nocturne", CLOTH)
        ns.OrdersUI.Draw()
        check("[10] a cancel drops the count on the next draw",
            ns.OrdersUI.Info().auc == "FACTEUR ORDERS \194\183 1 item",
            ns.OrdersUI.Info().auc)
    end

    -- ==================== [11] QM-212: the press CREATES the list and says so
    -- The copy box is the FALLBACK now: with a table write that takes, the press
    -- leaves one chat line naming the list, the count and where to find it.
    do
        local ns = world(files, { flag = true, auc = true, exists = true, lists = fixtureLists() })
        ns.Main:Toggle()
        ns.Tabs.Select("orders")
        -- the three orders go STRAIGHT into the save: no Add()/Edit() wrapper may
        -- refresh the list first, or the press would prove nothing
        ns.db.stock = {
            nocturne = {
                [tostring(ARROW)] = { order = 50, toon = "Nocturne" },
                [tostring(CLOTH)] = { order = 10, toon = "Nocturne" },
            },
            coppegate = {
                [tostring(HERB)] = { order = 100, toon = "Coppegate" },
            },
        }
        check("[11] no 'Facteur orders' record exists before the press",
            CountOurs(_G.AUCTIONATOR_SHOPPING_LISTS) == 0,
            Serialize(_G.AUCTIONATOR_SHOPPING_LISTS))
        local btn = aucButton(ns)
        check("[11] the button exists", type(btn) == "table")
        local said = #chat
        local ok = pcall(btn.Click, btn)
        local lists = _G.AUCTIONATOR_SHOPPING_LISTS
        check("[11] the press creates EXACTLY ONE record named 'Facteur orders'",
            ok and CountOurs(lists) == 1,
            tostring(ok) .. " :: " .. tostring(CountOurs(lists)))
        check("[11] ...holding the three names, sorted",
            Joined(Items(lists)) == "Linen Cloth^Sharp Arrow^Silverleaf", Joined(Items(lists)))
        check("[11] ...in Auctionator's sorted position, before the player's lists",
            type(lists) == "table" and lists[1] and lists[1].name == "Facteur orders",
            type(lists) == "table" and lists[1] and lists[1].name)
        local mine = Serialize(lists)
        local others = mine:gsub("Facteur orders{[^}]*}%[[^%]]*%][^|]*|", "", 1)
        check("[11] ...and the player's two lists are byte-identical",
            others == Serialize(fixtureLists()), others)
        check("[11] the chat line says the list was refreshed and reports 3",
            #chat > said
                and has(chat[#chat], 'Auctionator list "Facteur orders" refreshed - 3 item(s)')
                and has(chat[#chat], "Auctionator > Buy > Facteur orders"),
            tostring(chat[#chat]))
        check("[11] ...and NO copy box was opened", ns.OrdersUI.Info().copy == false)
        check("[11] ...and the clipboard was never called", #clipped == 0, tostring(#clipped))

        -- [12] the second press: idempotent, same sentence, still no box
        local once = Serialize(_G.AUCTIONATOR_SHOPPING_LISTS)
        local said2 = #chat
        local ok2 = pcall(btn.Click, btn)
        check("[12] a second press leaves the saved table byte-identical",
            ok2 and Serialize(_G.AUCTIONATOR_SHOPPING_LISTS) == once,
            Serialize(_G.AUCTIONATOR_SHOPPING_LISTS))
        check("[12] ...still reports 3", #chat > said2
            and has(chat[#chat], "refreshed - 3 item(s)"), tostring(chat[#chat]))
        check("[12] ...and still shows no copy box", ns.OrdersUI.Info().copy == false)
        check("[12] ...and the clipboard is still never called", #clipped == 0, tostring(#clipped))
    end

    -- ================ [13] QM-212: with Orders OFF the record does not survive
    do
        local theirs = {
            { name = "Facteur orders", items = { "Sharp Arrow", "Linen Cloth" }, isTemporary = false },
            { name = "My mats", items = { "Silverleaf", "Copper Ore" }, isTemporary = false },
            { name = "Zeta", items = { "Linen Cloth" }, isTemporary = false },
        }
        local before = Serialize({ theirs[2], theirs[3] })
        local ns = world(files, { flag = nil, auc = true, exists = true, lists = theirs })
        check("[13] the stale record is in the saved table before the sync",
            CountOurs(_G.AUCTIONATOR_SHOPPING_LISTS) == 1,
            Serialize(_G.AUCTIONATOR_SHOPPING_LISTS))
        check("[13] ...and /fac debug shows it while the flag is off",
            has(ns.ShopList.DebugLine(), 'present=2 items (orders off)'),
            ns.ShopList.DebugLine())
        local report = ns.ShopList.Sync()
        local lists = _G.AUCTIONATOR_SHOPPING_LISTS
        check("[13] with Orders OFF the sync REMOVES our record",
            CountOurs(lists) == 0, Serialize(lists))
        check("[13] ...S.last.why names it",
            report and report.why == "orders off", report and report.why)
        check("[13] ...and S.last says it removed one",
            report and report.removed == true, report and tostring(report.removed))
        check("[13] ...and the player's two lists are untouched, byte-identical",
            Serialize(lists) == before, Serialize(lists))
        check("[13] ...and Auctionator was told (EventBus fired for our list)",
            _G.__bus and #_G.__bus.fired >= 1 and _G.__bus.fired[1].arg == "Facteur orders",
            _G.__bus and #_G.__bus.fired)
        -- a second sync is a no-op: nothing to remove, still "orders off"
        local again = ns.ShopList.Sync()
        check("[13] ...a second sync finds nothing to remove",
            again and again.removed == false and again.why == "orders off",
            again and tostring(again.removed))
        check("[13] ...and the table did not move", Serialize(lists) == before, Serialize(lists))
    end

    -- ===================== [14] QM-212: zero open orders -> nothing to buy
    do
        local ns = world(files, { flag = true, auc = true, exists = true, lists = fixtureLists() })
        ns.Main:Toggle()
        ns.Tabs.Select("orders")
        local btn = aucButton(ns)
        local said = #chat
        local ok = pcall(btn.Click, btn)
        check("[14] with no open order no record is written",
            ok and CountOurs(_G.AUCTIONATOR_SHOPPING_LISTS) == 0,
            Serialize(_G.AUCTIONATOR_SHOPPING_LISTS))
        check("[14] ...the press says there is nothing to buy",
            #chat > said and has(chat[#chat], "nothing to buy")
                and has(chat[#chat], "list was removed"),
            tostring(chat[#chat]))
        check("[14] ...and shows no copy box", ns.OrdersUI.Info().copy == false)
        check("[14] ...and the clipboard was never called", #clipped == 0, tostring(#clipped))

        -- a stale record and no orders: the press takes it away too
        local stale = {
            { name = "Facteur orders", items = { "Sharp Arrow" }, isTemporary = false },
            { name = "Zeta", items = { "Linen Cloth" }, isTemporary = false },
        }
        local ns2 = world(files, { flag = true, auc = true, exists = true, lists = stale })
        ns2.Main:Toggle()
        ns2.Tabs.Select("orders")
        local btn2 = aucButton(ns2)
        local said2 = #chat
        pcall(btn2.Click, btn2)
        check("[14] ...and a stale record is gone after the press",
            CountOurs(_G.AUCTIONATOR_SHOPPING_LISTS) == 0,
            Serialize(_G.AUCTIONATOR_SHOPPING_LISTS))
        check("[14] ...saying the same thing",
            #chat > said2 and has(chat[#chat], "nothing to buy"), tostring(chat[#chat]))
    end

    -- ============ [16] QM-212: an unanswerable name writes nothing (pending)
    do
        local lists = {
            { name = "Facteur orders", items = { "Sharp Arrow" }, isTemporary = false },
            { name = "My mats", items = { "Silverleaf" }, isTemporary = false },
        }
        local before = Serialize(lists)
        local ns = world(files, { flag = true, auc = true, exists = true, lists = lists })
        -- the pending order goes into the save BEFORE anything reads it: the bag
        -- scan a Toggle() runs is itself a sync, and a sync with no order open
        -- correctly removes a record (that is [14], not this case)
        ns.db.stock = { nocturne = { [tostring(UNKNOWN)] = { order = 3, toon = "Nocturne" } } }
        ns.Main:Toggle()
        ns.Tabs.Select("orders")
        local btn = aucButton(ns)
        local said = #chat
        local ok = pcall(btn.Click, btn)
        check("[16] a pending name writes NOTHING (no partial write)",
            ok and Serialize(_G.AUCTIONATOR_SHOPPING_LISTS) == before,
            Serialize(_G.AUCTIONATOR_SHOPPING_LISTS))
        check("[16] ...the record already there is left exactly as it was",
            Joined(Items(_G.AUCTIONATOR_SHOPPING_LISTS)) == "Sharp Arrow",
            Joined(Items(_G.AUCTIONATOR_SHOPPING_LISTS)))
        check("[16] ...the chat line carries the module reason 'names pending'",
            #chat > said and has(chat[#chat], "names pending"), tostring(chat[#chat]))
        check("[16] ...the press went down the copy fallback",
            #chat > said and has(chat[#chat], "could not write the Auctionator list"),
            tostring(chat[#chat]))
        -- QM-212: every ordered name is unresolved, so the batch string is EMPTY:
        -- the fallback must say that instead of opening a box holding only the
        -- list name (Export returning an invented payload is mutate-orderscopy's M10)
        check("[16] ...and the fallback says there is nothing to copy",
            #chat > said and has(chat[#chat], "nothing to copy"), tostring(chat[#chat]))
        check("[16] ...and no empty box was forced open", ns.OrdersUI.Info().copy == false)
        check("[16] ...and the clipboard was never called", #clipped == 0, tostring(#clipped))
    end

    -- ================= [17] QM-212: the clipboard is NEVER called
    -- world() installs a recording CopyToClipboard (`clipped`); a press in every
    -- outcome -- written, nothing to buy, feature off, Auctionator absent -- must
    -- leave it empty. The real client refuses the call (ADDON_ACTION_FORBIDDEN).
    do
        local calls = 0
        local function press(opts, setup)
            local ns = world(files, opts)
            ns.Main:Toggle()
            pcall(function() ns.Tabs.Select("orders") end)
            if setup then setup(ns) end
            local btn = aucButton(ns)
            if btn then pcall(btn.Click, btn) end
            calls = calls + #clipped
        end
        press({ flag = true, auc = true, exists = true, lists = fixtureLists() }, function(ns)
            ns.db.stock = { nocturne = { [tostring(ARROW)] = { order = 5, toon = "Nocturne" } } }
        end)
        press({ flag = true, auc = true, exists = true, lists = fixtureLists() })   -- nothing to buy
        press({ flag = true, auc = true, exists = true, lists = fixtureLists() }, function(ns)
            ns.db.flags.orders = nil                                              -- feature off
        end)
        press({ flag = true, lists = nil }, function(ns)                          -- Auctionator absent
            ns.db.stock = { nocturne = { [tostring(ARROW)] = { order = 5, toon = "Nocturne" } } }
        end)
        check("[17] the clipboard spy recorded ZERO calls across every press", calls == 0,
            tostring(calls))
    end

    -- ================ [18] QM-212: /fac debug names the list state
    do
        local function debugText(ns)
            local ok, dump = pcall(ns.Debug.Build)
            return ok and type(dump) == "string" and dump or ""
        end

        local ns = world(files, { flag = true, auc = true, exists = true, lists = fixtureLists() })
        ns.Main:Toggle()
        order(ns, "Nocturne", ARROW, 500)
        order(ns, "Nocturne", CLOTH, 10)
        local text = debugText(ns)
        check('[18] present: list="Facteur orders" present=2 items',
            has(text, 'list="Facteur orders" present=2 items'), text:match('list="[^"\n]*'))

        local ns2 = world(files, { flag = true, auc = true, exists = true, lists = fixtureLists() })
        ns2.Main:Toggle()
        text = debugText(ns2)
        check('[18] absent: list="Facteur orders" absent',
            has(text, 'list="Facteur orders" absent'), text:match('list="[^"\n]*'))

        local weird = { { name = "Weird", items = "not a list" } }
        local ns3 = world(files, { flag = true, auc = true, exists = true, lists = weird })
        ns3.Main:Toggle()
        text = debugText(ns3)
        check("[18] refusal: the shape reason is named",
            has(text, 'list="Facteur orders" unreadable (record #1 is not { name, items })'),
            text:match('list="[^"\n]*'))

        local ns4 = world(files, { flag = true, lists = nil })
        ns4.Main:Toggle()
        text = debugText(ns4)
        check("[18] not installed: absent (Auctionator not installed)",
            has(text, 'list="Facteur orders" absent (Auctionator not installed)'),
            text:match('list="[^"\n]*'))
    end

    -- ============== [19] QM-216: a floor-only row never enters the list
    -- A keep floor (`hold`, no `order`) shares the book but is not an order:
    -- `state = "open"` keeps it out (requested == 0), so a floored item must
    -- leave the list empty and the button reading 0 items.
    do
        local ns = world(files, { flag = true, auc = true, exists = true, lists = fixtureLists() })
        ns.Main:Toggle()
        ns.Orders.SetHold("Nocturne", ARROW, 20)      -- floor only: no order
        ns.ShopList.Sync()
        local lists = _G.AUCTIONATOR_SHOPPING_LISTS
        check("[19] a floor-only row is NOT written into the list",
            Ours(lists) == nil, Serialize(lists))
        local names, pending, distinct = ns.ShopList.Wanted()
        check("[19] ...Wanted() names nothing", #names == 0 and #pending == 0,
            #names .. " names, " .. #pending .. " pending")
        check("[19] ...distinct is 0", distinct == 0, distinct)
        ns.Tabs.Select("orders")
        ns.OrdersUI.Draw()
        check("[19] ...the button reads 0 items",
            ns.OrdersUI.Info().auc == "FACTEUR ORDERS \194\183 0 items",
            ns.OrdersUI.Info().auc)
    end

    -- ============== [20] QM-216: a real order IS in the list (floor beside it)
    do
        local ns = world(files, { flag = true, auc = true, exists = true, lists = fixtureLists() })
        ns.Main:Toggle()
        ns.Orders.SetHold("Nocturne", ARROW, 20)      -- the floor stays...
        order(ns, "Nocturne", ARROW, 15)              -- ...and a real order beside it
        local lists = _G.AUCTIONATOR_SHOPPING_LISTS
        check("[20] an item with BOTH an order and a floor IS written",
            Joined(Items(lists)) == "Sharp Arrow", Joined(Items(lists)))
        local _, _, distinct = ns.ShopList.Wanted()
        check("[20] ...distinct counts it once", distinct == 1, distinct)
        ns.Tabs.Select("orders")
        ns.OrdersUI.Draw()
        check("[20] ...and the button reads 1 item",
            ns.OrdersUI.Info().auc == "FACTEUR ORDERS \194\183 1 item",
            ns.OrdersUI.Info().auc)
    end

    -- ===== [21] QM-216: in-transit units alone are not an order
    do
        local ns = world(files, { flag = true, auc = true, exists = true, lists = fixtureLists() })
        ns.Main:Toggle()
        ns.Orders.SetHold("Nocturne", ARROW, 20)      -- a floor...
        ns.Credits.CreditItems("Nocturne", ARROW, 10, "order", 1000)  -- ...10 in the mail
        ns.ShopList.Sync()
        -- prove the fixture drives the state acceptance 3 names
        local all = ns.Orders.Deficits(nil, { state = "all" })
        check("[21] the fixture row really is in_transit with requested 0",
            #all == 1 and all[1].state == "in_transit" and all[1].requested == 0,
            all[1] and (tostring(all[1].state) .. "/" .. tostring(all[1].requested)))
        local lists = _G.AUCTIONATOR_SHOPPING_LISTS
        check("[21] a floor row with only in-transit units is NOT written",
            Ours(lists) == nil, Serialize(lists))
        local names, _, distinct = ns.ShopList.Wanted()
        check("[21] ...Wanted() names nothing and distinct is 0",
            #names == 0 and distinct == 0, #names .. "/" .. distinct)
    end

    -- ===== [22] QM-216: mixed fixture -- 2 orders + 3 floors -> 2 names
    do
        local ns = world(files, { flag = true, auc = true, exists = true, lists = fixtureLists() })
        ns.Main:Toggle()
        -- three floors (hold, no order): Copper Ore, Silverleaf, Light Leather
        ns.Orders.SetHold("Nocturne", 2770, 20)
        ns.Orders.SetHold("Nocturne", 765, 20)
        ns.Orders.SetHold("Nocturne", 2318, 20)
        order(ns, "Nocturne", CLOTH, 10)              -- a real order
        order(ns, "Nocturne", ARROW, 15)              -- a real order
        ns.ShopList.Sync()
        local lists = _G.AUCTIONATOR_SHOPPING_LISTS
        local items = Items(lists)
        check("[22] exactly 2 names in the record", #items == 2, Joined(items))
        check("[22] ...the TWO orders, in Auctionator's sort order",
            Joined(items) == "Linen Cloth^Sharp Arrow", Joined(items))
        check("[22] ...none of the three floors leaked in",
            not has(Joined(items), "Copper Ore") and not has(Joined(items), "Silverleaf")
                and not has(Joined(items), "Light Leather"), Joined(items))
        local _, _, distinct = ns.ShopList.Wanted()
        check("[22] ...distinct is 2 (orders only)", distinct == 2, distinct)
        ns.Tabs.Select("orders")
        ns.OrdersUI.Draw()
        check("[22] ...and the button reads 2 items",
            ns.OrdersUI.Info().auc == "FACTEUR ORDERS \194\183 2 items",
            ns.OrdersUI.Info().auc)
    end

    -- ===== [23] QM-216: cancelled and filled orders are not in the list
    do
        local ns = world(files, { flag = true, auc = true, exists = true, lists = fixtureLists() })
        ns.Main:Toggle()
        order(ns, "Nocturne", ARROW, 10)              -- will be cancelled
        order(ns, "Nocturne", CLOTH, 10)              -- will be filled
        order(ns, "Nocturne", HERB, 5)                -- stays open
        ns.Orders.Cancel("Nocturne", ARROW)
        ns.Orders.Observe({ { entry = { itemID = CLOTH, count = 10 } } }, "Nocturne", 1000)
        -- prove the fixture really carries one cancelled and one filled
        local states = {}
        for _, r in ipairs(ns.Orders.Deficits(nil, { state = "all" })) do states[r.itemID] = r.state end
        check("[23] the fixture has one cancelled and one filled order",
            states[ARROW] == "cancelled" and states[CLOTH] == "filled",
            tostring(states[ARROW]) .. "/" .. tostring(states[CLOTH]))
        local lists = _G.AUCTIONATOR_SHOPPING_LISTS
        check("[23] only the still-open order is listed",
            Joined(Items(lists)) == "Silverleaf", Joined(Items(lists)))
        check("[23] ...the cancelled name is absent",
            not has(Joined(Items(lists)), "Sharp Arrow"), Joined(Items(lists)))
        check("[23] ...the filled name is absent",
            not has(Joined(Items(lists)), "Linen Cloth"), Joined(Items(lists)))
        local _, _, distinct = ns.ShopList.Wanted()
        check("[23] ...distinct is 1", distinct == 1, distinct)
    end

    -- ===== [24] QM-216: an unanswerable order writes nothing (names pending)
    do
        local lists = {
            { name = "Facteur orders", items = { "Sharp Arrow" }, isTemporary = false },
            { name = "My mats", items = { "Silverleaf" }, isTemporary = false },
        }
        local before = Serialize(lists)
        local ns = world(files, { flag = true, auc = true, exists = true, lists = lists })
        ns.db.stock = { nocturne = { [tostring(UNKNOWN)] = { order = 3, toon = "Nocturne" } } }
        ns.Main:Toggle()
        local report = ns.ShopList.Sync()
        check("[24] an unanswerable name is reported as 'names pending'",
            report and report.why == "names pending", report and report.why)
        check("[24] ...no partial write: the record is byte-identical",
            Serialize(_G.AUCTIONATOR_SHOPPING_LISTS) == before,
            Serialize(_G.AUCTIONATOR_SHOPPING_LISTS))
        local names, pending, distinct = ns.ShopList.Wanted()
        check("[24] ...Wanted() names nothing, one pending, distinct 1",
            #names == 0 and #pending == 1 and distinct == 1,
            #names .. "/" .. #pending .. "/" .. distinct)
    end


    -- ========== [25] QM-228: the press writes through the v1 API and takes the trip
    -- One press, in this order: the list is written through Auctionator's own API
    -- (each term carrying its quantity), the AH frame is opened where the player
    -- stands at an auctioneer, the Shopping tab is selected through LibAHTab, and
    -- our list is expanded in its ListsContainer. One chat line, count included.
    do
        local ns = world(files, { flag = true, auc = true, exists = true,
            lists = fixtureLists(), api = true, lib = true, shop = true, ah = "closed" })
        ns.Main:Toggle()
        ns.Tabs.Select("orders")
        ns.db.stock = {
            nocturne = {
                [tostring(ARROW)] = { order = 50, toon = "Nocturne" },
                [tostring(CLOTH)] = { order = 10, toon = "Nocturne" },
            },
        }
        local btn = aucButton(ns)
        check("[25] the button exists", type(btn) == "table")
        local said = #chat
        local ok = pcall(btn.Click, btn)
        local lists = _G.AUCTIONATOR_SHOPPING_LISTS
        local rec = Ours(lists)
        check("[25] the API wrote exactly ONE record named 'Facteur orders'",
            ok and type(rec) == "table" and CountOurs(lists) == 1,
            tostring(ok) .. " :: " .. Serialize(lists))
        check("[25] ...one term per item, sorted, each carrying its QUANTITY",
            type(rec) == "table" and #rec.items == 2
                and rec.items[1] == '"Linen Cloth";;;;;;;;;;;#;;10'
                and rec.items[2] == '"Sharp Arrow";;;;;;;;;;;#;;50',
            (type(rec) == "table" and Joined(rec.items) or "no record")
                .. " path=" .. tostring(ns.ShopList.Info().path)
                .. " apiErr=" .. tostring(ns.ShopList.Info().apiErr))
        check("[25] ...the caller id is this addon",
            _G.__api.calls[1] and _G.__api.calls[1].caller == "Facteur",
            _G.__api.calls[1] and tostring(_G.__api.calls[1].caller))
        check("[25] ...and the player's lists are byte-identical",
            Others(lists) == Serialize(fixtureLists()),
            Others(lists) .. " vs " .. Serialize(fixtureLists()))
        check("[25] /fac debug says path=api", has(ns.ShopList.DebugLine(), "path=api"),
            ns.ShopList.DebugLine())

        -- the trip, in order: the list, then the AH, then the tab, then the list view
        check("[25] the AH frame was opened (ShowUIPanel) once", _G.__shown == 1,
            tostring(_G.__shown))
        check("[25] the call order is list -> ah -> tab -> expand",
            table.concat(log, ",") == "convert,convert,create,ah,select,expand",
            table.concat(log, ","))
        check("[25] ...the Shopping tab was selected through LibAHTab",
            _G.__lib.selected == "AuctionatorTabs_Shopping", tostring(_G.__lib.selected))
        check("[25] ...and OUR list is the expanded one",
            _G.__shopframe.expanded == "Facteur orders", tostring(_G.__shopframe.expanded))
        check("[25] /fac debug says tab=selected", has(ns.ShopList.DebugLine(), "tab=selected"),
            ns.ShopList.DebugLine())

        check("[25] ONE chat line reports the count and the tab",
            #chat == said + 1 and has(chat[#chat], 'refreshed - 2 item(s)')
                and has(chat[#chat], "Shopping tab open"),
            tostring(chat[#chat]))
        check("[25] ...and the clipboard was never called", #clipped == 0, tostring(#clipped))

        -- a second press is byte-identical: the terms did not change, so the API
        -- is not asked to replace the list again (no churn in its own UI)
        local once = Serialize(_G.AUCTIONATOR_SHOPPING_LISTS)
        local said2 = #chat
        _G.__api.calls = {}
        pcall(btn.Click, btn)
        check("[25] a second press leaves the list byte-identical",
            Serialize(_G.AUCTIONATOR_SHOPPING_LISTS) == once,
            Serialize(_G.AUCTIONATOR_SHOPPING_LISTS))
        check("[25] ...and does not ask the API to rewrite it",
            (function()
                local n = 0
                for _, c in ipairs(_G.__api.calls) do
                    if c.fn == "CreateShoppingList" then n = n + 1 end
                end
                return n == 0
            end)(), #_G.__api.calls)
        check("[25] ...while still reporting the same count",
            #chat == said2 + 1 and has(chat[#chat], "refreshed - 2 item(s)"),
            tostring(chat[#chat]))
    end

    -- ============ [26] QM-228: the quantity is what is STILL NEEDED, not the order
    -- order 20, the bank alt holds 5, 3 more are in the mail -> buy 12.
    do
        local ns = world(files, { flag = true, auc = true, exists = true,
            lists = fixtureLists(), api = true })
        ns.Main:Toggle()
        ns.db.stock = { nocturne = { [tostring(ARROW)] = { order = 20, toon = "Nocturne" } } }
        ns.db.counts = { coppegate = { [tostring(ARROW)] = { count = 5, at = 1000 } } }
        ns.Credits.CreditItems("Nocturne", ARROW, 3, "order", 1000)
        local row = ns.Orders.Deficits(nil, { state = "open" })[1]
        check("[26] the fixture's BUY really is 12 (20 - 5 held - 3 in transit)",
            row and row.buy == 12, row and row.buy)
        ns.ShopList.Sync()
        local rec = Ours(_G.AUCTIONATOR_SHOPPING_LISTS)
        check("[26] the term carries 12",
            type(rec) == "table" and rec.items[1] == '"Sharp Arrow";;;;;;;;;;;#;;12',
            type(rec) == "table" and Joined(rec.items))
        check("[26] ...NOT the raw order (20) and not what is held (5)",
            type(rec) == "table" and not has(rec.items[1], "#;;20")
                and not has(rec.items[1], "#;;15"), type(rec) == "table" and Joined(rec.items))
    end

    -- ============ [27] QM-228: no v1 API -> the table write, and debug says so
    do
        local ns = world(files, { flag = true, auc = true, exists = true, lists = fixtureLists() })
        ns.Main:Toggle()
        ns.Tabs.Select("orders")
        ns.db.stock = { nocturne = { [tostring(ARROW)] = { order = 5, toon = "Nocturne" } } }
        local btn = aucButton(ns)
        pcall(btn.Click, btn)
        check("[27] without v1 the record holds plain NAMES (QM-212's write)",
            Joined(Items(_G.AUCTIONATOR_SHOPPING_LISTS)) == "Sharp Arrow",
            Joined(Items(_G.AUCTIONATOR_SHOPPING_LISTS)))
        check("[27] ...and /fac debug says path=table",
            has(ns.ShopList.DebugLine(), "path=table"), ns.ShopList.DebugLine())
        check("[27] ...with no tab attempt recorded",
            has(ns.ShopList.DebugLine(), "tab=skipped"), ns.ShopList.DebugLine())
    end

    -- ============ [28] QM-228: ORDERS off removes the record on BOTH paths
    do
        -- a FRESH fixture per world: the saved table is handed in by REFERENCE,
        -- so reusing one object would hand the second world a stripped table
        local function staleTerms()
            return {
                { name = "Facteur orders", items = { '"Sharp Arrow";;;;;;;;;;;#;;5' }, isTemporary = false },
                { name = "My mats", items = { "Silverleaf" }, isTemporary = false },
            }
        end
        local theirs = Serialize({ staleTerms()[2] })
        -- api path: the ListManager is told (it fires the delete the open tab reads)
        local ns = world(files, { flag = nil, auc = true, exists = true, lists = staleTerms(), api = true })
        local report = ns.ShopList.Sync()
        check("[28] api path: no 'Facteur orders' record survives",
            CountOurs(_G.AUCTIONATOR_SHOPPING_LISTS) == 0,
            Serialize(_G.AUCTIONATOR_SHOPPING_LISTS))
        check("[28] ...Auctionator's own manager was asked to delete it",
            #_G.__manager.deleted == 1 and _G.__manager.deleted[1] == "Facteur orders",
            #_G.__manager.deleted)
        check("[28] ...the report says one was removed", report and report.removed == true,
            tostring(report and report.removed))
        check("[28] ...and the player's list is byte-identical",
            Serialize(_G.AUCTIONATOR_SHOPPING_LISTS) == theirs,
            Serialize(_G.AUCTIONATOR_SHOPPING_LISTS))

        -- table path: same fixture, no manager -> the sweep is the proof
        local ns2 = world(files, { flag = nil, auc = true, exists = true, lists = staleTerms() })
        local report2 = ns2.ShopList.Sync()
        check("[28] table path: no 'Facteur orders' record survives either",
            CountOurs(_G.AUCTIONATOR_SHOPPING_LISTS) == 0,
            Serialize(_G.AUCTIONATOR_SHOPPING_LISTS))
        check("[28] ...report says one was removed", report2 and report2.removed == true,
            tostring(report2 and report2.removed))
        check("[28] ...and the player's list is byte-identical",
            Serialize(_G.AUCTIONATOR_SHOPPING_LISTS) == theirs,
            Serialize(_G.AUCTIONATOR_SHOPPING_LISTS))
    end

    -- ============ [29] QM-228: not at an auctioneer -> no frame call, one line
    do
        local ns = world(files, { flag = true, auc = true, exists = true,
            lists = fixtureLists(), api = true, lib = true, shop = true, ah = "far" })
        ns.Main:Toggle()
        ns.Tabs.Select("orders")
        ns.db.stock = { nocturne = { [tostring(ARROW)] = { order = 5, toon = "Nocturne" } } }
        local btn = aucButton(ns)
        local said = #chat
        pcall(btn.Click, btn)
        check("[29] the list is still refreshed", type(Ours(_G.AUCTIONATOR_SHOPPING_LISTS)) == "table",
            Serialize(_G.AUCTIONATOR_SHOPPING_LISTS))
        check("[29] ...the AH frame was NOT opened", _G.__shown == nil,
            tostring(_G.__shown))
        check("[29] ...the Shopping tab was NOT touched",
            _G.__lib.selected == nil and not has(table.concat(log, ","), "select"),
            tostring(_G.__lib.selected))
        check("[29] ...one chat line names the auctioneer",
            #chat == said + 1 and has(chat[#chat], "not at an auctioneer"),
            tostring(chat[#chat]))
        check("[29] ...and debug records tab=skipped",
            has(ns.ShopList.DebugLine(), "tab=skipped"), ns.ShopList.DebugLine())
    end

    -- ============ [30] QM-228: an API that THROWS falls back and says why
    do
        local ns = world(files, { flag = true, auc = true, exists = true,
            lists = fixtureLists(), api = true })
        ns.Main:Toggle()
        _G.__api.throw = true
        ns.db.stock = { nocturne = { [tostring(ARROW)] = { order = 5, toon = "Nocturne" } } }
        local report = ns.ShopList.Sync()
        check("[30] a throwing API still writes the list (table path)",
            Joined(Items(_G.AUCTIONATOR_SHOPPING_LISTS)) == "Sharp Arrow",
            Joined(Items(_G.AUCTIONATOR_SHOPPING_LISTS)))
        check("[30] ...and /fac debug names the API's own refusal",
            has(ns.ShopList.DebugLine(), "path=table")
                and has(ns.ShopList.DebugLine(), 'api="'),
            ns.ShopList.DebugLine())
        check("[30] ...the report still counts the items", report and report.count == 1,
            report and report.count)
    end

    -- ============ [31] QM-228: no LibAHTab -> the list is written, the tab is said
    do
        local ns = world(files, { flag = true, auc = true, exists = true,
            lists = fixtureLists(), api = true, shop = true, ah = "open" })
        ns.Main:Toggle()
        ns.Tabs.Select("orders")
        ns.db.stock = { nocturne = { [tostring(ARROW)] = { order = 5, toon = "Nocturne" } } }
        local btn = aucButton(ns)
        local said = #chat
        pcall(btn.Click, btn)
        check("[31] the list is written through the API anyway",
            type(Ours(_G.AUCTIONATOR_SHOPPING_LISTS)) == "table",
            Serialize(_G.AUCTIONATOR_SHOPPING_LISTS))
        check("[31] /fac debug names the missing tab library",
            has(ns.ShopList.DebugLine(), "no LibAHTab"), ns.ShopList.DebugLine())
        check("[31] ...and one chat line tells the player to open it himself",
            #chat == said + 1 and has(chat[#chat], "could not be selected"),
            tostring(chat[#chat]))
        check("[31] ...no list was expanded behind his back",
            _G.__shopframe.expanded == nil, tostring(_G.__shopframe.expanded))
    end

    print(("\norders-auctionator: %d passed, %d failed"):format(passes, failures))
    if failures > 0 then error("orders-auctionator suite: " .. failures .. " failure(s)") end
end

_G.RUN = run
