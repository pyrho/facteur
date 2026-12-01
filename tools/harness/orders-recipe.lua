-- orders-recipe.lua -- QM-082 evidence: recipe orders (Logic/Recipes.lua +
-- Logic/Orders.lua's recipe block + UI/Orders.lua's group bands).
--
-- Run after harness.lua (it replaces RUN, so it runs on its own):
--   cd tools/harness && node run.js <addonDir> harness.lua orders-recipe.lua
--
-- The fixture is the card's synthetic schematic:
--
--   recipe 20001 "Enchant Bracer", craftedItemQuantity = 2
--     Feather       x5  required   (item 2934)
--     Light Leather x3  required   (item 2318)
--     Coarse Thread x1  optional   (item 2320)
--
-- What this suite proves, in the card's own order:
--   [0]  the fixture normalises: yield 2, signature "2318:3|2934:5", required
--        slots only, the optional slot named and NOT orderable.
--   [1]  acceptance 1: crafts = 4 -> Feather 20, Leather 12, Coarse Thread NOT
--        ordered, header `4 crafts · 2 reagents`, and the crafted item is never
--        a row of its own.
--   [2]  acceptance 2: "4 of the crafted item" -> crafts = 2 -> 10 / 6, header
--        `2 crafts for 4 items` (yield-aware: never assume 1).
--   [3]  acceptance 3: crafts 4 -> 10 -> BOTH reagents re-derived (50 / 30).
--   [4]  acceptance 4: editing Feather to 7 detaches it; crafts 10 leaves it at
--        7, re-derives Leather to 30, header `1 of 2 reagents detached`.
--   [5]  acceptance 5: re-apply puts Feather back to 50 and clears detached.
--   [6]  acceptance 6: Leather x3 -> x4 is flagged `recipe changed` with the
--        OLD quantities intact (never silently rewritten); re-apply -> 50 / 40.
--   [7]  acceptance 7: an unreadable schematic (nil, or a throwing tracked read)
--        is `recipe unresolved`, no crash, existing rows kept.
--   [8]  acceptance 8: crafts = 0 is refused by the UI with a message and
--        stores nothing.
--   [9]  acceptance 9: with flags.orders off nothing runs and the client is
--        never asked for the tracked list.
--  [10]  syncing: TRADE_SKILL_SHOW / TRACKED_RECIPE_UPDATE / PLAYER_ENTERING_WORLD
--        read the client; the page follows.
--  [11]  a tracked recipe with no order is listed with `+ ORDER` and the crafts
--        box, and NOTHING is auto-created (the card's mutant (g)).
--  [12]  untracking does not delete the order: it reads `no longer tracked`.
--  [13]  alternatives: one slot, two acceptable reagents -> first ordered, the
--        row says `or: <other>`, the other is not.
--  [14]  the guardrail: no transaction call in the tree, no SendMail.
--
-- Mutants this suite is written to kill (tools/harness/mutate-orders-recipe.py):
--   (a) the multiplier applied to only the first reagent
--   (b) the optional slot ordered
--   (c) detach overwritten by the multiplier
--   (d) crafts = 0 accepted
--   (e) the yield assumed to be 1
--   (f) a changed schematic silently rewritten
--   (g) orders auto-created from tracking without confirmation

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
local calls = {}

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
end

local frames = {}
local chat = {}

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
        w.SetSize = function(s, ww, hh) rawset(s, "__size", { ww, hh }); rawset(s, "__w", ww); rawset(s, "__h", hh) end
        w.SetPoint = function(s, ...)
            local pts = rawget(s, "__pts") or {}
            pts[#pts + 1] = { ... }
            rawset(s, "__pts", pts)
        end
        w.ClearAllPoints = function(s) rawset(s, "__pts", {}) end
        w.EnableMouse = function(s, v) rawset(s, "__mouse", v ~= false) end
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

local FEATHER, LEATHER, THREAD, BRACER = 2934, 2318, 2320, 5000
local RECIPE = 20001

--- The card's synthetic schematic. `leather` is the multiplier the fixture
--- hands the recipe (3 on the card, 4 for the `recipe changed` case).
local function fixture(leather)
    return {
        recipeID = RECIPE,
        name = "Enchant Bracer",
        craftedItemQuantity = 2,
        outputItemID = BRACER,
        reagentSlotSchematics = {
            { required = true, quantityRequired = 5, reagents = { { itemID = FEATHER } } },
            { required = true, quantityRequired = leather or 3, reagents = { { itemID = LEATHER } } },
            { required = false, quantityRequired = 1, reagents = { { itemID = THREAD } } },
        },
    }
end

local function withItems()
    local real = _G.C_Item and _G.C_Item.GetItemInfo
    override("C_Item.GetItemInfo", function(id)
        id = tonumber(id)
        local names = { [FEATHER] = "Feather", [THREAD] = "Coarse Thread", [BRACER] = "Enchant Bracer" }
        if names[id] then
            return names[id], ("|cff9d9d9d|Hitem:%d::::::::::|h[%s]|h|r"):format(id, names[id]),
                1, 1, 1, "Trade Goods", "x", 20, "", "icon", 1, 7, 6, 0, 0, 0, true, ""
        end
        if real then return real(id) end
        return nil
    end)
end

--- One world. `opts`:
---   flag         ns.db.flags.orders (default true; false = off)
---   tracked      the ids GetRecipesTracked answers (default { RECIPE })
---   schematics   id -> schematic (default the card fixture)
---   trackedThrows / schematicThrows / schematicNil   break the client on purpose
---   stock        ns.db.stock rows to seed
---   build        build the window + the ORDERS page
local function world(files, opts)
    opts = opts or {}
    reset()
    frames = {}
    chat = {}
    calls = { tracked = 0, schematic = 0, trackedIs = 0 }
    instrument()
    override("C_ChatInfo", { Print = function(t) chat[#chat + 1] = tostring(t) end })
    withItems()
    local schematics = opts.schematics
        or ({ [RECIPE] = fixture(opts.leather) })
    if opts.schematicNil then schematics = {} end
    override("C_TradeSkillUI", {
        GetRecipesTracked = function(isRecraft)
            calls.tracked = calls.tracked + 1
            if opts.trackedThrows then error("no profession open") end
            if isRecraft then return {} end
            return opts.tracked or { RECIPE }
        end,
        IsRecipeTracked = function(id, isRecraft)
            calls.trackedIs = calls.trackedIs + 1
            return false
        end,
        GetAllRecipeIDs = function()
            calls.all = (calls.all or 0) + 1
            return {}
        end,
        GetRecipeSchematic = function(id, isRecraft)
            calls.schematic = calls.schematic + 1
            if opts.schematicThrows then error("schematic unavailable") end
            return schematics[tonumber(id)]
        end,
    })
    local db = {}
    if opts.flag ~= false then db.flags = { orders = true } end
    if opts.stock then db.stock = opts.stock end
    _G.FacteurDB = db
    local ns = loadFresh(files)
    ns.db.roles = { bank = "Coppegate" }
    ns.db.known = { Nocturne = true, Coppegate = true }
    if opts.build ~= false then
        ns.Main:Toggle()
        ns.Tabs.Select("orders")
    end
    return ns
end

-- ------------------------------------------------------------------ readers
local function stockRow(ns, itemID, toon)
    local key = ns.Orders.Key(toon or "Nocturne")
    local book = ns.db.stock and ns.db.stock[key]
    return book and book[tostring(itemID)] or nil
end

local function orderOf(ns, itemID, toon)
    local row = stockRow(ns, itemID, toon)
    return row and tonumber(row.order) or nil
end

local function groupOf(ns, recipeID, toon)
    for _, g in ipairs(ns.Orders.RecipeGroups({ toon = toon or "Nocturne" })) do
        if g.recipeID == (recipeID or RECIPE) then return g end
    end
    return nil
end

local function pageHeader(ns, i)
    local info = ns.OrdersUI.Info()
    return info.headers and info.headers[i or 1] or nil
end

local function walk(w, fn)
    if type(w) ~= "table" then return end
    fn(w)
    for _, kid in ipairs(rawget(w, "__children") or {}) do walk(kid, fn) end
end

--- The first Button under `root` whose label reads `label` (the player's path).
local function findButton(root, label)
    local found
    walk(root, function(w)
        if found or rawget(w, "__kind") ~= "Button" then return end
        local fs = w.label
        if fs and fs.GetText and fs:GetText() == label then found = w end
    end)
    return found
end

--- Deliver a client event the way the client does (the watcher frame).
local function fire(event, a, b)
    local frame = _G.FacteurRecipeWatch
    if not frame or type(frame.__scripts) ~= "table" or type(frame.__scripts.OnEvent) ~= "function" then
        return false, "no watcher"
    end
    return pcall(frame.__scripts.OnEvent, frame, event, a, b)
end

-- ===========================================================================
local function run(files)
    -- ============================================ [0] the fixture normalises
    do
        local ns = world(files, { build = false })
        check("[0] ns.Recipes is wired", type(ns.Recipes) == "table"
            and type(ns.Recipes.Read) == "function")
        local read = ns.Recipes.Refresh()
        check("[0] the tracked list is read from the client",
            read.answered == true and #read.ids == 1 and read.ids[1] == RECIPE,
            ("how=%s ids=%d"):format(tostring(read.how), #read.ids))
        check("[0] ...via the client's own GetRecipesTracked",
            read.how == "GetRecipesTracked", read.how)
        local sch = ns.Recipes.Schematic(RECIPE)
        check("[0] the schematic normalises", type(sch) == "table")
        check("[0] the yield is the schematic's 2, never assumed", sch and sch.yieldMin == 2
            and sch.yieldMax == 2, sch and tostring(sch.yieldMin))
        check("[0] the signature is the sorted id:qty set",
            sch and sch.signature == "2318:3|2934:5", sch and sch.signature)
        check("[0] two required slots, one optional", sch and #sch.required == 2
            and #sch.optional == 1, sch and ("%d/%d"):format(#sch.required, #sch.optional))
        check("[0] the optional slot is named optional and is not orderable",
            sch and sch.optional[1] and sch.optional[1].orderable == false
            and sch.optional[1].why == "optional", sch and sch.optional[1] and sch.optional[1].why)
        check("[0] the crafted item is the schematic's outputItemID",
            sch and sch.outputItemID == BRACER, sch and tostring(sch.outputItemID))
    end

    -- ============================ [1] acceptance 1: crafts = 4 multiplies
    do
        local ns = world(files)
        local ok, why = ns.Orders.AddRecipe("Nocturne", RECIPE, 4)
        check("[1] the recipe order is accepted", ok == true, why)
        check("[1] Feather x5 at 4 crafts = 20", orderOf(ns, FEATHER) == 20,
            tostring(orderOf(ns, FEATHER)))
        check("[1] the optional slot is NOT ordered (no Coarse Thread row)",
            orderOf(ns, THREAD) == nil and stockRow(ns, THREAD) == nil,
            tostring(orderOf(ns, THREAD)))
        check("[1] the crafted item is never an order row",
            orderOf(ns, BRACER) == nil and stockRow(ns, BRACER) == nil)
        local g = groupOf(ns)
        check("[1] the group header reads '4 crafts . 2 reagents'",
            g and g.header == "Enchant Bracer \194\183 4 crafts \194\183 2 reagents",
            g and g.header)
        check("[1] the group is one group with two reagent rows",
            g and g.crafts == 4 and g.total == 2, g and ("%d/%d"):format(g.crafts, g.total))
        ns.OrdersUI.Draw()
        check("[1] the page draws the group header above its reagents",
            pageHeader(ns) and pageHeader(ns).header == g.header,
            pageHeader(ns) and pageHeader(ns).header)
        check("[1] the tab counts the two reagents as open orders",
            #ns.Orders.Deficits() == 2, #ns.Orders.Deficits())
    end

    -- =================== [2] acceptance 2: "4 of the crafted item" is yield-aware
    do
        local ns = world(files)
        local ok, why = ns.Orders.AddRecipeItems("Nocturne", RECIPE, 4)
        check("[2] ordering 4 items is accepted", ok == true, why)
        check("[2] 4 items at a yield of 2 = 2 crafts", orderOf(ns, FEATHER) == 10,
            tostring(orderOf(ns, FEATHER)))
        check("[2] ...and Leather 6, not 12", orderOf(ns, LEATHER) == 6,
            tostring(orderOf(ns, LEATHER)))
        local g = groupOf(ns)
        check("[2] the header says which entry was used: '2 crafts for 4 items'",
            g and has(g.header, "2 crafts for 4 items"), g and g.header)
        check("[2] ...and still names the reagents", g and has(g.header, "2 reagents"),
            g and g.header)
        -- the UI box takes the same spelling
        local count, mode = ns.OrdersUI.CraftsEntry("4 items")
        check("[2] the UI box understands '4 items'", count == 4 and mode == "items",
            tostring(count) .. "/" .. tostring(mode))
    end

    -- ============ [3][4][5][6] the multiplier, detach, re-apply, recipe change
    local ns = world(files)
    do
        ns.Orders.AddRecipe("Nocturne", RECIPE, 4)
        local ok = ns.Orders.Crafts("Nocturne", RECIPE, 10)
        check("[3] crafts 4 -> 10 is accepted", ok == true)
        check("[3] every reagent is re-derived (Feather 50, Leather 30)",
            orderOf(ns, FEATHER) == 50 and orderOf(ns, LEATHER) == 30,
            ("feather=%s leather=%s"):format(tostring(orderOf(ns, FEATHER)),
                tostring(orderOf(ns, LEATHER))))
        check("[3] the group's craft count reads 10", groupOf(ns) and groupOf(ns).crafts == 10)
        check("[3] ...and the header follows it",
            has(groupOf(ns).header, "10 crafts"), groupOf(ns).header)

        -- the player path: the band's CRAFTS box + APPLY (not just the model call)
        ns.OrdersUI.Draw()
        local applyBtn = findButton(ns.OrdersUI.Frame(), "APPLY")
        check("[3] the group band offers a CRAFTS box and APPLY", type(applyBtn) == "table")
        if applyBtn then
            local box = rawget(applyBtn, "__parent") and rawget(applyBtn, "__parent").crafts
            check("[3] ...with an editable crafts box", box ~= nil and box.SetText ~= nil)
            if box then box:SetText("4") end
            pcall(applyBtn.__scripts.OnClick, applyBtn)
        end
        check("[3] ...and APPLY re-derives every reagent from the typed count",
            orderOf(ns, FEATHER) == 20 and orderOf(ns, LEATHER) == 12,
            ("feather=%s leather=%s"):format(tostring(orderOf(ns, FEATHER)),
                tostring(orderOf(ns, LEATHER))))

        -- acceptance 4: the player fixes one reagent by hand
        ns.Orders.Edit("Nocturne", FEATHER, 7)
        check("[4] editing a reagent detaches it",
            stockRow(ns, FEATHER).detached == true)
        ns.Orders.Crafts("Nocturne", RECIPE, 10)
        check("[4] the detached reagent keeps 7 through the multiplier",
            orderOf(ns, FEATHER) == 7, tostring(orderOf(ns, FEATHER)))
        check("[4] ...while the other reagent still re-derives (30)",
            orderOf(ns, LEATHER) == 30, tostring(orderOf(ns, LEATHER)))
        check("[4] the header reads '1 of 2 reagents detached'",
            has(groupOf(ns).header, "1 of 2 reagents detached"), groupOf(ns).header)
        ns.OrdersUI.Draw()
        check("[4] the group offers re-apply", ns.OrdersUI.Info().headers[1]
            and ns.OrdersUI.Info().headers[1].reapply == true)

        -- acceptance 5: re-apply re-derives the lot
        local okR = ns.Orders.Reapply("Nocturne", RECIPE)
        check("[5] re-apply is accepted", okR == true)
        check("[5] Feather is back to 50", orderOf(ns, FEATHER) == 50,
            tostring(orderOf(ns, FEATHER)))
        check("[5] ...and the detached mark is cleared",
            stockRow(ns, FEATHER).detached == nil)
        check("[5] ...so the header has no detached clause",
            not has(groupOf(ns).header, "detached"), groupOf(ns).header)

        -- acceptance 6: the recipe changes under the order
        local before = { feather = orderOf(ns, FEATHER), leather = orderOf(ns, LEATHER) }
        _G.C_TradeSkillUI.GetRecipeSchematic = function(id) return fixture(4) end
        ns.Recipes.Schematic(RECIPE, true)
        local g = groupOf(ns)
        check("[6] a changed schematic is flagged 'recipe changed'",
            g and g.state == "changed", g and g.state)
        check("[6] ...and the header says it",
            g and has(g.header, "recipe changed"), g and g.header)
        check("[6] ...the old quantities stay (Feather 50, Leather 30)",
            orderOf(ns, FEATHER) == before.feather and orderOf(ns, LEATHER) == before.leather,
            ("feather=%s leather=%s"):format(tostring(orderOf(ns, FEATHER)),
                tostring(orderOf(ns, LEATHER))))
        check("[6] ...and the new reagent count is NOT applied on read",
            orderOf(ns, LEATHER) ~= 40, tostring(orderOf(ns, LEATHER)))
        ns.Orders.Reapply("Nocturne", RECIPE)
        check("[6] re-apply gives Feather 50, Leather 40",
            orderOf(ns, FEATHER) == 50 and orderOf(ns, LEATHER) == 40,
            ("feather=%s leather=%s"):format(tostring(orderOf(ns, FEATHER)),
                tostring(orderOf(ns, LEATHER))))
        check("[6] ...and the group is in sync again", groupOf(ns).state == "ok",
            groupOf(ns).state)
    end

    -- ====================== [7] acceptance 7: an unreadable schematic
    do
        local ns = world(files)
        ns.Orders.AddRecipe("Nocturne", RECIPE, 4)
        -- the client stops answering the schematic (profession patch, page shut)
        override("C_TradeSkillUI", {
            GetRecipesTracked = function() return { RECIPE } end,
            IsRecipeTracked = function() return true end,
            GetRecipeSchematic = function() return nil end,
        })
        local ok, line = pcall(function() return ns.Recipes.Refresh() end)
        check("[7] a nil schematic does not throw", ok, line)
        local g = groupOf(ns)
        check("[7] the group reads 'recipe unresolved'", g and g.state == "unresolved",
            g and g.state)
        check("[7] ...and the header says it", g and has(g.header, "recipe unresolved"),
            g and g.header)
        check("[7] ...and every saved quantity is kept (20 / 12)",
            orderOf(ns, FEATHER) == 20 and orderOf(ns, LEATHER) == 12,
            ("feather=%s leather=%s"):format(tostring(orderOf(ns, FEATHER)),
                tostring(orderOf(ns, LEATHER))))
        check("[7] ...and both rows are still on the tab",
            #ns.Orders.Deficits() == 2, #ns.Orders.Deficits())
        check("[7] nothing was dropped from the save",
            stockRow(ns, FEATHER) ~= nil and stockRow(ns, LEATHER) ~= nil)

        -- the tracked read itself throws (no profession page, or a bad day)
        override("C_TradeSkillUI", {
            GetRecipesTracked = function() error("no profession open") end,
            IsRecipeTracked = function() error("no profession open") end,
            GetAllRecipeIDs = function() error("no profession open") end,
            GetRecipeSchematic = function() error("no profession open") end,
        })
        local okT = pcall(function() ns.Recipes.Refresh() end)
        check("[7] a throwing tracked read does not throw", okT)
        check("[7] ...and the saved rows survive it",
            stockRow(ns, FEATHER) ~= nil and stockRow(ns, LEATHER) ~= nil)
        check("[7] ...and the debug line reports the client did not answer",
            has(ns.Recipes.Line(), "client answered: no"), ns.Recipes.Line())
    end

    -- ================== [8] acceptance 8: crafts = 0 is refused by the UI
    do
        local ns = world(files)
        ns.Orders.AddRecipe("Nocturne", RECIPE, 4)
        local said = #chat
        local ok, why = ns.OrdersUI.SubmitCrafts(RECIPE, "0", "Nocturne")
        check("[8] the UI refuses a zero-craft order", ok == false, tostring(why))
        check("[8] ...with a sentence the player can read",
            has(tostring(why), "zero-craft order is a cancelled order"), tostring(why))
        check("[8] ...and prints it", has(chat[#chat] or "", "zero-craft"), chat[#chat])
        check("[8] nothing is stored: the quantities are untouched",
            orderOf(ns, FEATHER) == 20 and orderOf(ns, LEATHER) == 12,
            ("feather=%s leather=%s"):format(tostring(orderOf(ns, FEATHER)),
                tostring(orderOf(ns, LEATHER))))
        check("[8] ...the craft count is still 4", groupOf(ns).crafts == 4,
            groupOf(ns).crafts)
        check("[8] ...and the model refuses it too",
            ns.Orders.Crafts("Nocturne", RECIPE, 0) == false)
        check("[8] ...and AddRecipe refuses it",
            ns.Orders.AddRecipe("Nocturne", RECIPE, 0) == false)
    end

    -- ================= [9] acceptance 9: the flag off reads nothing at all
    do
        local ns = world(files, { flag = false, build = false })
        check("[9] the flag is off", ns.Orders.On() == false)
        check("[9] ...and ns.Recipes says so", ns.Recipes.On() == false)
        local ok, why = ns.Recipes.Refresh()
        check("[9] a refresh with the flag off reads nothing",
            calls.tracked == 0 and calls.schematic == 0,
            ("tracked=%d schematic=%d"):format(calls.tracked, calls.schematic))
        check("[9] ...and answers empty", ok and #ok.ids == 0 and ok.answered == false,
            ok and tostring(ok.answered))
        local okAdd, whyAdd = ns.Orders.AddRecipe("Nocturne", RECIPE, 4)
        check("[9] ...and a recipe order cannot be added", okAdd == false, whyAdd)
        check("[9] ...and no tracked recipe is listed",
            #ns.Orders.TrackedRecipes() == 0)
        check("[9] ...and no recipe group is built", #ns.Orders.RecipeGroups() == 0)
        check("[9] ...and no stock row was written", ns.db.stock == nil)
        -- the events must not read the client either
        local okEvent = fire("TRADE_SKILL_SHOW")
        check("[9] a TRADE_SKILL_SHOW with the flag off touches the client not at all",
            okEvent and calls.tracked == 0 and calls.schematic == 0,
            ("tracked=%d schematic=%d"):format(calls.tracked, calls.schematic))
        check("[9] the debug line says recipes: off",
            has(ns.Recipes.Line(), "recipes: off"), ns.Recipes.Line())
    end

    -- ==================================== [10] syncing from the client events
    do
        local ns = world(files, { build = false })
        check("[10] before any event nothing has been read", calls.tracked == 0,
            calls.tracked)
        local ok = fire("TRADE_SKILL_SHOW")
        check("[10] TRADE_SKILL_SHOW reads the tracked list",
            ok and calls.tracked >= 1, ("ok=%s calls=%d"):format(tostring(ok), calls.tracked))
        check("[10] ...and the profession page counts as open",
            ns.Recipes.PageOpen() == true)
        check("[10] ...and the schematic was resolved", calls.schematic >= 1,
            calls.schematic)
        fire("TRADE_SKILL_CLOSE")
        check("[10] TRADE_SKILL_CLOSE closes it", ns.Recipes.PageOpen() == false)
        local before = calls.tracked
        fire("TRACKED_RECIPE_UPDATE", RECIPE, true)
        check("[10] TRACKED_RECIPE_UPDATE re-reads", calls.tracked > before,
            ("before=%d after=%d"):format(before, calls.tracked))
        local at = ns.Recipes.Info().lastEvent
        check("[10] ...and the event is recorded for /fac debug",
            at and at.event == "TRACKED_RECIPE_UPDATE" and at.a == RECIPE,
            at and tostring(at.event))
        fire("PLAYER_ENTERING_WORLD")
        check("[10] PLAYER_ENTERING_WORLD reads with the page closed",
            ns.Recipes.PageOpen() == false and ns.Recipes.Info().last.page == false)
        -- the card's TRADE_SKILL_UPDATE does not exist on 16001: registering it
        -- must be best effort, never a load error (the module loaded, above)
        check("[10] the watcher frame exists and carries the events",
            _G.FacteurRecipeWatch ~= nil)
    end

    -- ============ [11] a tracked recipe with no order: + ORDER, never auto
    do
        local ns = world(files, { build = true })
        ns.Recipes.Refresh()
        local tracked = ns.Orders.TrackedRecipes()
        check("[11] the tracked recipe is listed", #tracked == 1
            and tracked[1].recipeID == RECIPE, #tracked)
        check("[11] ...with no order yet", tracked[1].hasGroup == false)
        check("[11] tracking alone creates NO order (the player confirms)",
            #ns.Orders.Deficits() == 0 and stockRow(ns, FEATHER) == nil,
            tostring(ns.db.stock))
        check("[11] ...and no stock row exists for any reagent",
            stockRow(ns, FEATHER) == nil and stockRow(ns, LEATHER) == nil)
        ns.OrdersUI.Draw()
        local info = ns.OrdersUI.Info()
        check("[11] the page draws the TRACKED RECIPES line",
            info.tracked and info.tracked[1] and has(info.tracked[1].name, "Enchant Bracer"),
            info.tracked and info.tracked[1] and info.tracked[1].name)
        check("[11] ...with the yield spelled out",
            info.tracked[1] and has(info.tracked[1].name, "yields 2"),
            info.tracked[1] and info.tracked[1].name)
        -- the player's click: a crafts box and + ORDER
        local ok = ns.OrdersUI.SubmitCrafts(RECIPE, "3", "Nocturne")
        check("[11] + ORDER with 3 creates the order", ok == true)
        check("[11] ...Feather 15, Leather 9",
            orderOf(ns, FEATHER) == 15 and orderOf(ns, LEATHER) == 9,
            ("feather=%s leather=%s"):format(tostring(orderOf(ns, FEATHER)),
                tostring(orderOf(ns, LEATHER))))
        check("[11] ...and the tracked line drops off (it has a group now)",
            #ns.Orders.TrackedRecipes() == 1 and ns.Orders.TrackedRecipes()[1].hasGroup == true)
    end

    -- ================================ [12] untracking keeps the order
    do
        local ns = world(files)
        ns.Orders.AddRecipe("Nocturne", RECIPE, 4)
        override("C_TradeSkillUI", {
            GetRecipesTracked = function() return {} end,
            IsRecipeTracked = function() return false end,
            GetRecipeSchematic = function(id) return fixture(3) end,
        })
        ns.Recipes.Refresh()
        local g = groupOf(ns)
        check("[12] an untracked recipe keeps its order", #ns.Orders.Deficits() == 2,
            #ns.Orders.Deficits())
        check("[12] ...and reads 'no longer tracked'", g and g.state == "untracked",
            g and g.state)
        check("[12] ...in the header too", g and has(g.header, "no longer tracked"),
            g and g.header)
        check("[12] ...with the quantities untouched",
            orderOf(ns, FEATHER) == 20 and orderOf(ns, LEATHER) == 12)
    end

    -- ================================= [13] alternatives are not expanded
    do
        local alt = fixture(3)
        alt.reagentSlotSchematics[2].reagents = {
            { itemID = LEATHER }, { itemID = THREAD },
        }
        local ns = world(files, { schematics = { [RECIPE] = alt } })
        ns.Orders.AddRecipe("Nocturne", RECIPE, 4)
        check("[13] only the FIRST acceptable reagent is ordered",
            orderOf(ns, LEATHER) == 12 and orderOf(ns, THREAD) == nil,
            ("leather=%s thread=%s"):format(tostring(orderOf(ns, LEATHER)),
                tostring(orderOf(ns, THREAD))))
        local row = nil
        for _, r in ipairs(ns.Orders.Deficits()) do
            if r.itemID == LEATHER then row = r end
        end
        check("[13] the row says 'or: <the other name>'",
            row and has(row.orText, "or: Coarse Thread"), row and row.orText)
        check("[13] ...and the group still has two reagents",
            groupOf(ns).total == 2, groupOf(ns).total)
        -- rule 2: picking the alternative writes the CHOSEN reagent detached
        local okPick = ns.Orders.Pick("Nocturne", RECIPE, THREAD)
        check("[13] picking an alternative is accepted", okPick == true)
        check("[13] ...the chosen reagent is ordered at the slot's quantity",
            orderOf(ns, THREAD) == 12, tostring(orderOf(ns, THREAD)))
        check("[13] ...as a DETACHED row (a choice, not a derivation)",
            stockRow(ns, THREAD) and stockRow(ns, THREAD).detached == true)
        check("[13] ...and the stand-in is cancelled, never deleted",
            stockRow(ns, LEATHER).cancelled == true and orderOf(ns, LEATHER) == 12,
            tostring(orderOf(ns, LEATHER)))
    end

    -- ================================ [14] the guardrail: no automation
    do
        local banned = { "BuyItem", "PostItem", "PlaceBid", "StartAuctions", "SendMail" }
        local hits = {}
        for _, f in ipairs(type(SRC_TEXT) == "table" and SRC_TEXT or {}) do
            if f.name == "Logic/Recipes.lua" or f.name == "Logic/Orders.lua"
                or f.name == "UI/Orders.lua" then
                for line in (f.code .. "\n"):gmatch("([^\n]*)\n") do
                    local code = line:gsub("%-%-.*$", "")
                    for _, word in ipairs(banned) do
                        if code:find(word, 1, true) then
                            hits[#hits + 1] = f.name .. ": " .. word
                        end
                    end
                end
            end
        end
        check("[14] the recipe files carry no transaction call", #hits == 0,
            table.concat(hits, ", "))
        local seenRecipes = false
        for _, f in ipairs(type(SRC_TEXT) == "table" and SRC_TEXT or {}) do
            if f.name == "Logic/Recipes.lua" then seenRecipes = true end
        end
        check("[14] Logic/Recipes.lua is part of the shipped tree", seenRecipes)
    end

    print(("\norders-recipe: %d passed, %d failed"):format(passes, failures))
    if failures > 0 then error("orders-recipe suite: " .. failures .. " failure(s)") end
end

_G.RUN = run
