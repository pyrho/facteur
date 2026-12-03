-- qm020b.lua -- QM-020b evidence: the DESTINATION choice for a floored item's
-- surplus. QM-020a kept the arithmetic (floor -> sendCount / keepCount / reason);
-- this suite pins who receives it: the short roster of that item, one surplus
-- stack per character (largest shortfall first, never the toon you are on),
-- then the bank alt, with the row hint that says why it went to the bank.
-- Run AFTER harness.lua (it uses that strict widget/API stub); it replaces RUN:
--
--   node run.js <addonDir> harness.lua qm020b.lua
--
-- Blocks:
--   [1] four 6-stacks, floor 6, two short alts + the bank alt: the three surplus
--       stacks go Amelia, Brinwen, bank -- in that order -- with the counts per
--       recipient, and the delivery Judge hands Mail:Fill for each of them.
--   [2] more surplus stacks than short characters: the second surplus stack of
--       the same item falls back to the bank alt, with the "everyone has N" hint.
--   [3] a short character that IS the toon you are on is skipped (and the roster
--       really does name it first -- positive control).
--   [4] Syndicator off: bank alt, and the exact "nobody checked" hint.
--   [5] nobody short: bank alt, and the exact "everyone has N" hint.
--   [6] nothing over the floor: zero mail rows, and no fill line at all.
--   [7] the keep cap keeps its own destination (the bank alt) -- routing is
--       floor-only.
--   [8] one chat line per fill plan, not one per row and not one per rescan.
--   [9] QM-020f: no bank alt set -- a short character still gets its stack.
--  [10] QM-020f: a throwing Syndicator API reads "nobody checked", not "nobody short".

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

local function countOf(list, pred)
    local n = 0
    for _, v in ipairs(list) do if pred(v) then n = n + 1 end end
    return n
end

-- ----------------------------------------------------------------- the world
local baseline = {}
for k in pairs(_G) do baseline[k] = true end
local originals = {}

-- A stub entry replaced for one scenario. A dotted name walks the stub table,
-- so a suite plants C_Item.GetItemInfo instead of a bare global the client does
-- not have (wow_api_diff: bare GetItemInfo is NOT AVAILABLE on Forever).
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

--- Plant Syndicator's read-only API. `answer` is called as answer(itemID) and
--- returns the GetInventoryInfoByItemID shape. opts.chars is what
--- GetAllCharacters() returns; absent means the function is not on the API.
local function plantSyndicator(answer, opts)
    opts = opts or {}
    local API = {
        GetInventoryInfoByItemID = function(itemID)
            if opts.throws then error("syndicator exploded") end
            return answer(itemID)
        end,
        IsReady = function() return true end,
    }
    if opts.chars then
        API.GetAllCharacters = function() return opts.chars end
    end
    override("Syndicator", { API = API })
end

--- One character record the way Syndicator's ItemSummaries builds it.
local function person(name, bags, bank, mail, equipped)
    return { character = name, realmNormalized = "Test", className = "PALADIN",
        race = "Human", sex = 2, bags = bags or 0, bank = bank or 0, mail = mail or 0,
        equipped = equipped or 0, auctions = 0, void = 0 }
end

local function spread(rows) return { characters = rows or {}, guilds = {} } end

--- A live bag world: `slots` is { [slot] = { id = , count = } } in bag 0.
local function buildWorld(slots, chat)
    local bags = { [0] = { size = 8, slots = slots or {} }, [1] = { size = 4, slots = {} } }
    local ITEM = { [2589] = "Linen Cloth", [2770] = "Copper Ore", [765] = "Silverleaf",
        [2318] = "Light Leather" }
    local function link(id) return ("|cff9d9d9d|Hitem:%d::::::::::|h[%s]|h|r"):format(id, ITEM[id] or "?") end

    override("GetTime", function() return 1000 end)
    override("InCombatLockdown", function() return false end)
    override("print", function(...)
        local parts = {}
        for i = 1, select("#", ...) do parts[#parts + 1] = tostring((select(i, ...))) end
        chat[#chat + 1] = table.concat(parts, " ")
    end)
    override("C_Container", {
        GetContainerNumSlots = function(b) return bags[b] and bags[b].size or 0 end,
        GetContainerNumFreeSlots = function(b)
            local free = 0
            for s = 1, (bags[b] and bags[b].size or 0) do
                if not bags[b].slots[s] then free = free + 1 end
            end
            return free, 0
        end,
        GetContainerItemLink = function(b, s)
            local st = bags[b] and bags[b].slots[s]
            return st and link(st.id) or nil
        end,
        GetContainerItemInfo = function(b, s)
            local st = bags[b] and bags[b].slots[s]
            if not st then return nil end
            return { itemID = st.id, stackCount = st.count, quality = 1,
                isLocked = st.locked == true, hyperlink = link(st.id) }
        end,
        PickupContainerItem = function() return nil end,
    })
    override("C_Item.GetItemInfo", function(id)
        local name = ITEM[id]
        if not name then return nil end
        return name, link(id), 1, 1, 1, "Trade Goods", "x", 20, "", "icon", 1, 7, 5, 0, 0, 0, false
    end)
    return { bags = bags }
end

local function clothRows(rows)
    local list = {}
    for _, r in ipairs(rows) do if r.entry.itemID == 2589 then list[#list + 1] = r end end
    return list
end

--- The units each recipient is queued to get, per name, from the rows.
local function unitsByTo(rows)
    local out2 = {}
    for _, r in ipairs(rows) do
        if r.verdict == "mail" and type(r.to) == "string" then
            out2[r.to] = (out2[r.to] or 0) + (tonumber(r.sendCount) or 0)
        end
    end
    return out2
end

--- Run fn and report whether the ns.Call counters (errors and misses) moved
--- (same helper as qm020a.lua; QM-020f block [10] needs it).
local function quietRun(ns, fn)
    local before = ns.CallStats()
    local e0, m0 = before.errors, before.missing
    local ok, err = pcall(fn)
    local after = ns.CallStats()
    local dE, dM = after.errors - e0, after.missing - m0
    return dE == 0 and dM == 0 and ok, ("%+d errors %+d misses%s"):format(dE, dM,
        ok and "" or (" (threw: " .. tostring(err) .. ")"))
end

-- ------------------------------------------------------------------- cases

local function run(files)
    -- ================================================================== 1
    -- Four 6-stacks, floor 6, two short alts and the bank alt: the first stack
    -- fills the floor here, the next three go out one per shortfall, then bank.
    reset()
    do
        local chat = {}
        buildWorld({
            [1] = { id = 2589, count = 6 }, [2] = { id = 2589, count = 6 },
            [3] = { id = 2589, count = 6 }, [4] = { id = 2589, count = 6 },
        }, chat)
        -- Amelia holds 0, Brinwen 2; the bank alt already holds plenty, so it
        -- is not "short" (it is a role target, so it IS in the known roster).
        plantSyndicator(function()
            return spread({ person("Amelia", 0, 0, 0), person("Brinwen", 2, 0, 0),
                person("Coppergate", 100, 0, 0) })
        end, { chars = { "Amelia-Forever-Test", "Brinwen-Forever-Test", "Coppergate-Forever-Test" } })
        local ns = loadFresh(files)
        ns.Alts:Set("bank", "Coppergate")
        ns.Judge:SetMinimum(2589, 6)
        local rows = clothRows(ns.Judge:Verdicts())

        check("[1] four cloth stacks judged", #rows == 4, #rows)
        check("[1] the first stack fills the floor here", rows[1] and rows[1].verdict == "keep"
            and rows[1].reason == "Everyone needs 6", rows[1] and tostring(rows[1].reason))
        check("[1] surplus 1 goes to the biggest shortfall (Amelia)",
            rows[2] and rows[2].to == "Amelia" and rows[2].sendCount == 6,
            rows[2] and (tostring(rows[2].to) .. "/" .. tostring(rows[2].sendCount)))
        -- QM-021: each short character is capped at its OWN shortfall. Brinwen
        -- holds 2 of 6 (short 4): she gets 4, split off the third stack, and the
        -- 2 left of it ride with the fourth stack to the bank alt (8 in all).
        check("[1] surplus 2 goes to the next short character (Brinwen), capped at her shortfall of 4",
            rows[3] and rows[3].to == "Brinwen" and rows[3].sendCount == 4,
            rows[3] and (tostring(rows[3].to) .. "/" .. tostring(rows[3].sendCount)))
        check("[1] surplus 3 falls back to the bank alt: the rest of that stack + the fourth (8)",
            rows[4] and rows[4].to == "Coppergate" and rows[4].sendCount == 8,
            rows[4] and (tostring(rows[4].to) .. "/" .. tostring(rows[4].sendCount)))
        local units = unitsByTo(rows)
        check("[1] counts per recipient: 6 to Amelia, 4 to Brinwen, 8 to the bank",
            units.Amelia == 6 and units.Brinwen == 4 and units.Coppergate == 8,
            ("%s/%s/%s"):format(tostring(units.Amelia), tostring(units.Brinwen),
                tostring(units.Coppergate)))
        check("[1] routing is not a verdict: the reason is still the floor's",
            rows[2] and rows[2].reason == "Everyone needs 6 (send 6)",
            rows[2] and tostring(rows[2].reason))

        -- The delivery Judge hands Mail:Fill is one recipient at a time, and it
        -- carries that recipient's own stack (the contract Mail:Fill expects).
        local to1, items1 = ns.Judge:FirstDeliveryFrom(rows)
        check("[1] the first delivery is Amelia's own 6-stack",
            to1 == "Amelia" and items1 and #items1 == 1 and items1[1].count == 6
            and items1[1].stackCount == 6 and items1[1].split == false
            and items1[1].slot == 2,
            to1 and items1 and items1[1] and ("%s/%s/%s/%s"):format(tostring(to1),
                tostring(items1[1].count), tostring(items1[1].split), tostring(items1[1].slot)))
        local to2, items2 = ns.Judge:FirstDeliveryFrom({ rows[3] })
        check("[1] Brinwen's delivery is 4 split off the third stack",
            to2 == "Brinwen" and items2 and #items2 == 1 and items2[1].count == 4
            and items2[1].split == true and items2[1].slot == 3,
            to2 and items2 and items2[1] and ("%s/%s"):format(tostring(to2),
                tostring(items2[1].slot)))
        local to3, items3 = ns.Judge:FirstDeliveryFrom({ rows[4] })
        check("[1] the bank alt's delivery is two stacks: 2 split off slot 3, the whole slot 4",
            to3 == "Coppergate" and items3 and #items3 == 2 and items3[1].count == 2
            and items3[1].slot == 3 and items3[1].split == true
            and items3[2].count == 6 and items3[2].slot == 4 and items3[2].split == false,
            to3 and items3 and items3[1] and ("%s/%s"):format(tostring(to3),
                tostring(items3[1].slot)))

        local fills = {}
        for _, line in ipairs(chat) do if has(line, "Fill goes to") then fills[#fills + 1] = line end end
        check("[1] ONE chat line for the whole plan, not one per row", #fills == 1, #fills)
        check("[1] ...naming every recipient and the bank alt",
            fills[1] and has(fills[1], "Fill goes to Amelia, Brinwen and the bank alt"),
            fills[1])
        check("[1] only the bank fallback carries a hint",
            rows[2] and rows[2].floorHint == nil and rows[3] and rows[3].floorHint == nil
            and rows[4] and rows[4].floorHint == "everyone has 6 - surplus to the bank",
            rows[4] and tostring(rows[4].floorHint))
    end

    -- ================================================================== 2
    -- Three surplus stacks, one short character: the second surplus stack of
    -- the same item goes to the bank alt, and its hint says why.
    reset()
    do
        local chat = {}
        buildWorld({
            [1] = { id = 2589, count = 6 }, [2] = { id = 2589, count = 6 },
            [3] = { id = 2589, count = 6 },
        }, chat)
        plantSyndicator(function()
            return spread({ person("Amelia", 0, 0, 0), person("Coppergate", 100, 0, 0) })
        end, { chars = { "Amelia-Forever-Test", "Coppergate-Forever-Test" } })
        local ns = loadFresh(files)
        ns.Alts:Set("bank", "Coppergate")
        ns.Judge:SetMinimum(2589, 6)
        local rows = clothRows(ns.Judge:Verdicts())
        check("[2] surplus 1 is the only short character", rows[2] and rows[2].to == "Amelia",
            rows[2] and tostring(rows[2].to))
        check("[2] the short roster is exhausted -> bank alt",
            rows[3] and rows[3].to == "Coppergate", rows[3] and tostring(rows[3].to))
        check("[2] ...and the row says why", rows[3]
            and rows[3].floorHint == "everyone has 6 - surplus to the bank",
            rows[3] and tostring(rows[3].floorHint))
        check("[2] the hinted row is still a mail row, not a keep",
            rows[3] and rows[3].verdict == "mail" and rows[3].sendCount == 6,
            rows[3] and (tostring(rows[3].verdict) .. "/" .. tostring(rows[3].sendCount)))
    end

    -- ================================================================== 3
    -- The biggest shortfall is the toon you are on (Nocturne in this stub):
    -- it is skipped, and the stack goes to the next short character.
    reset()
    do
        local chat = {}
        buildWorld({
            [1] = { id = 2589, count = 6 }, [2] = { id = 2589, count = 6 },
            [3] = { id = 2589, count = 6 },
        }, chat)
        plantSyndicator(function()
            return spread({ person("Nocturne", 0, 0, 0), person("Brinwen", 2, 0, 0),
                person("Coppergate", 100, 0, 0) })
        end, { chars = { "Nocturne-Forever-Test", "Brinwen-Forever-Test", "Coppergate-Forever-Test" } })
        local ns = loadFresh(files)
        ns.Alts:Set("bank", "Coppergate")
        ns.Judge:SetMinimum(2589, 6)
        -- QM-096: the roster is the SHORT list -- the toon you are on holds its
        -- own floor locally and is never a recipient, so Short does not name it.
        local roster = ns.Synd.Short(2589, 6)
        check("[3] the short roster does NOT name the toon you are on",
            roster and #roster == 1 and roster[1].name == "Brinwen",
            roster and (#roster .. "/" .. tostring(roster[1] and roster[1].name)))
        local rows = clothRows(ns.Judge:Verdicts())
        check("[3] surplus 1 skips the toon you are on, to the next short character",
            rows[2] and rows[2].to == "Brinwen", rows[2] and tostring(rows[2].to))
        check("[3] no row is addressed to the toon you are on",
            countOf(rows, function(r) return r.to ~= nil and r.to == "Nocturne" end) == 0)
        check("[3] the roster is then exhausted -> bank alt",
            rows[3] and rows[3].to == "Coppergate", rows[3] and tostring(rows[3].to))
    end

    -- ================================================================== 4
    -- Syndicator off: bank alt, and the hint says the check never happened.
    reset()
    do
        local chat = {}
        buildWorld({ [1] = { id = 2589, count = 6 }, [2] = { id = 2589, count = 6 } }, chat)
        local ns = loadFresh(files)
        ns.Alts:Set("bank", "Coppergate")
        ns.Judge:SetMinimum(2589, 6)
        -- Positive control: the query itself answers nil, not {}.
        local list, why = ns.Synd.Short(2589, 6)
        check("[4] Short() answers nil, \"syndicator off\"",
            list == nil and why == "syndicator off", tostring(list) .. "/" .. tostring(why))
        local rows = clothRows(ns.Judge:Verdicts())
        check("[4] the surplus goes to the bank alt", rows[2] and rows[2].to == "Coppergate",
            rows[2] and tostring(rows[2].to))
        check("[4] ...with the exact \"nobody checked\" hint",
            rows[2] and rows[2].floorHint == "everyone needs 6 (nobody checked: syndicator off)",
            rows[2] and tostring(rows[2].floorHint))
        check("[4] the hint is a field, not the verdict",
            rows[2] and rows[2].verdict == "mail" and rows[2].to == "Coppergate",
            rows[2] and tostring(rows[2].verdict))
    end

    -- ================================================================== 5
    -- Syndicator answers and nobody is short: bank alt + its own hint.
    reset()
    do
        local chat = {}
        buildWorld({ [1] = { id = 2589, count = 6 }, [2] = { id = 2589, count = 6 } }, chat)
        plantSyndicator(function()
            return spread({ person("Amelia", 50, 0, 0), person("Coppergate", 100, 0, 0) })
        end, { chars = { "Amelia-Forever-Test", "Coppergate-Forever-Test" } })
        local ns = loadFresh(files)
        ns.Alts:Set("bank", "Coppergate")
        ns.Judge:SetMinimum(2589, 6)
        local roster = ns.Synd.Short(2589, 6)
        check("[5] the roster is empty, not nil", type(roster) == "table" and #roster == 0,
            tostring(roster and #roster))
        local rows = clothRows(ns.Judge:Verdicts())
        check("[5] the surplus goes to the bank alt", rows[2] and rows[2].to == "Coppergate",
            rows[2] and tostring(rows[2].to))
        check("[5] ...with the exact \"everyone has\" hint",
            rows[2] and rows[2].floorHint == "everyone has 6 - surplus to the bank",
            rows[2] and tostring(rows[2].floorHint))
    end

    -- ================================================================== 6
    -- Nothing is over the floor: no mail rows at all, and no fill line.
    reset()
    do
        local chat = {}
        buildWorld({ [1] = { id = 2589, count = 3 }, [2] = { id = 2589, count = 3 } }, chat)
        plantSyndicator(function() return spread({ person("Amelia", 0, 0, 0) }) end,
            { chars = { "Amelia-Forever-Test" } })
        local ns = loadFresh(files)
        ns.Alts:Set("bank", "Coppergate")
        ns.Judge:SetMinimum(2589, 6)
        local rows = clothRows(ns.Judge:Verdicts())
        check("[6] both stacks stay", rows[1] and rows[1].verdict == "keep"
            and rows[2] and rows[2].verdict == "keep",
            rows[2] and tostring(rows[2].verdict))
        check("[6] zero rows are queued for mail",
            countOf(rows, function(r) return r.verdict == "mail" end) == 0)
        check("[6] no fill line is printed",
            countOf(chat, function(line) return has(line, "Fill goes to") end) == 0)
        check("[6] no row carries a bank hint",
            rows[1].floorHint == nil and rows[2].floorHint == nil,
            tostring(rows[2].floorHint))
    end

    -- ================================================================== 7
    -- The keep cap keeps its own destination: routing is floor-only.
    reset()
    do
        local chat = {}
        buildWorld({ [1] = { id = 2589, count = 6 }, [2] = { id = 2589, count = 6 } }, chat)
        plantSyndicator(function()
            return spread({ person("Amelia", 0, 0, 0), person("Coppergate", 100, 0, 0) })
        end, { chars = { "Amelia-Forever-Test", "Coppergate-Forever-Test" } })
        local ns = loadFresh(files)
        ns.Alts:Set("bank", "Coppergate")
        ns.Judge:SetKeepCount(2589, 6)
        -- QM-020f: a cap row that reaches RouteFloorSends without the
        -- `row.floor` guard made Verdicts() THROW (B6), which ended the suite
        -- with a RUN error and no named FAIL. Catch it by name.
        local okV, verdicts = pcall(ns.Judge.Verdicts, ns.Judge)
        check("[7] a cap row is never handed to the floor router (Verdicts does not throw)",
            okV == true, tostring(verdicts))
        local rows = clothRows(okV and verdicts or {})
        check("[7] the cap's surplus still goes to the bank alt",
            rows[2] and rows[2].to == "Coppergate" and rows[2].sendCount == 6,
            rows[2] and tostring(rows[2].to))
        check("[7] ...and a cap row is not a floor row (no floor, no hint)",
            rows[2] and rows[2].floor == nil and rows[2].floorHint == nil,
            rows[2] and (tostring(rows[2].floor) .. "/" .. tostring(rows[2].floorHint)))
        check("[7] the window still reads a bank-only plan",
            ns.Judge:FillLine(rows) == "Fill goes to the bank alt",
            ns.Judge:FillLine(rows))
    end

    -- ================================================================== 8
    -- One line per plan: a rescan of the same bags prints nothing new.
    reset()
    do
        local chat = {}
        buildWorld({ [1] = { id = 2589, count = 6 }, [2] = { id = 2589, count = 6 } }, chat)
        plantSyndicator(function()
            return spread({ person("Amelia", 0, 0, 0), person("Coppergate", 100, 0, 0) })
        end, { chars = { "Amelia-Forever-Test", "Coppergate-Forever-Test" } })
        local ns = loadFresh(files)
        ns.Alts:Set("bank", "Coppergate")
        ns.Judge:SetMinimum(2589, 6)
        ns.Judge:Verdicts()
        local first = countOf(chat, function(line) return has(line, "Fill goes to") end)
        ns.Judge:Verdicts()
        local second = countOf(chat, function(line) return has(line, "Fill goes to") end)
        check("[8] the first scan announces the plan once", first == 1, first)
        check("[8] an identical rescan says nothing again", second == 1, second)

        -- A different plan is announced: the bank alt joins the line.
        ns.Judge:SetMinimum(2589, 3)
        ns.Judge:Verdicts()
        local third = countOf(chat, function(line) return has(line, "Fill goes to") end)
        check("[8] a changed plan is announced again", third == 2, third)
    end

    -- ================================================================== 9
    -- QM-020f: NO bank alt set. The floor pass must still run (B5: an early
    -- return on "no bank alt" skipped it), so a short character still gets
    -- its stack; once the roster is used up the rest stays here, with the
    -- reason saying why nothing is on its way.
    reset()
    do
        local chat = {}
        buildWorld({
            [1] = { id = 2589, count = 6 }, [2] = { id = 2589, count = 6 },
            [3] = { id = 2589, count = 6 },
        }, chat)
        plantSyndicator(function() return spread({ person("Amelia", 0, 0, 0) }) end,
            { chars = { "Amelia-Forever-Test" } })
        local ns = loadFresh(files)
        check("[9] the fixture really has no bank alt", ns.Alts:Bank() == nil, tostring(ns.Alts:Bank()))
        ns.Judge:SetMinimum(2589, 6)
        local rows = clothRows(ns.Judge:Verdicts())
        check("[9] the first stack fills the floor here", rows[1] and rows[1].verdict == "keep",
            rows[1] and tostring(rows[1].verdict))
        check("[9] the 2nd stack goes to the short character (Amelia) with no bank alt set",
            rows[2] and rows[2].verdict == "mail" and rows[2].to == "Amelia",
            rows[2] and (tostring(rows[2].verdict) .. "/" .. tostring(rows[2].to)))
        check("[9] the 3rd stack has nowhere to go: it stays, and the reason says '(no bank alt set)'",
            rows[3] and rows[3].verdict == "keep" and rows[3].to == nil and rows[3].sendCount == nil
            and has(rows[3].reason, "(no bank alt set)"),
            rows[3] and (tostring(rows[3].verdict) .. "/" .. tostring(rows[3].reason)))
        check("[9] the fill line names Amelia", has(chat[#chat], "Fill goes to Amelia"),
            tostring(chat[#chat]))
    end

    -- ================================================================== 10
    -- QM-020f: Syndicator's API THROWS: that is "nobody checked", not "nobody
    -- is short" -- the surplus still goes to the bank alt, with the line that
    -- says nobody looked (A6: Short returning {} reads as "everyone has 6").
    reset()
    do
        local chat = {}
        buildWorld({ [1] = { id = 2589, count = 6 }, [2] = { id = 2589, count = 6 } }, chat)
        plantSyndicator(function() return spread({}) end,
            { throws = true, chars = { "Amelia-Forever-Test" } })
        local ns = loadFresh(files)
        ns.Alts:Set("bank", "Coppergate")
        ns.Judge:SetMinimum(2589, 6)
        local list, why
        local quiet, detail = quietRun(ns, function() list, why = ns.Synd.Short(2589, 6) end)
        check("[10] a throwing API: Short() is nil + reason, not {}",
            list == nil and why == "syndicator off", type(list) .. "/" .. tostring(why))
        check("[10] ...no ns.Call counter moves", quiet, detail)
        local rows = clothRows(ns.Judge:Verdicts())
        check("[10] the surplus goes to the bank alt",
            rows[2] and rows[2].verdict == "mail" and rows[2].to == "Coppergate",
            rows[2] and (tostring(rows[2].verdict) .. "/" .. tostring(rows[2].to)))
        check("[10] ...with the exact \"nobody checked\" hint, not \"everyone has\"",
            rows[2] and rows[2].floorHint == "everyone needs 6 (nobody checked: syndicator off)",
            rows[2] and tostring(rows[2].floorHint))
    end

    -- ================================================================== 11
    -- QM-022, the player's own dump: he IS the bank alt. 26 units in two stacks
    -- (6 + 20, the order his dump printed), floor 20, a `mail -> Nocturne`
    -- override on the item, Nocturne +14 and Brinwen +5 short. 0.20.0 mailed all
    -- 26 to Nocturne. His words: "each character should have 20" -- 20 stay
    -- HERE, the 6 over it go to the biggest shortfall, nobody gets 26.
    reset()
    do
        local chat = {}
        override("UnitName", function() return "Amelia Bankerson", nil end)
        buildWorld({ [1] = { id = 2589, count = 6 }, [2] = { id = 2589, count = 20 } }, chat)
        plantSyndicator(function()
            return spread({ person("Amelia Bankerson", 26, 0, 0),
                person("Nocturne Shadowglide", 6, 0, 0), person("Brinwen Stonecursed", 15, 0, 0) })
        end, { chars = { "Amelia Bankerson-Forever-Test", "Nocturne Shadowglide-Forever-Test",
            "Brinwen Stonecursed-Forever-Test" } })
        local ns = loadFresh(files)
        ns.Alts:Set("bank", "Amelia Bankerson")
        ns.Judge:SetMinimum(2589, 20)
        -- the production path, not a hand-written db row
        local okOv = ns.Judge:SetOverride(2589, "mail", "Nocturne Shadowglide")
        check("[11] the player's mail override is stored", okOv == true)
        local roster = ns.Synd.Short(2589, 20)
        check("[11] positive control: the roster is Nocturne +14 then Brinwen +5",
            roster and #roster == 2 and roster[1].name == "Nocturne Shadowglide"
            and roster[1].short == 14 and roster[2].name == "Brinwen Stonecursed"
            and roster[2].short == 5, roster and #roster)
        local okV, verdicts = pcall(ns.Judge.Verdicts, ns.Judge)
        check("[11] judging does not throw", okV == true, tostring(verdicts))
        local rows = clothRows(okV and verdicts or {})
        local mailed = unitsByTo(rows)
        local kept = 0
        for _, r in ipairs(rows) do
            if r.verdict == "keep" then
                kept = kept + (tonumber(r.units) or tonumber(r.entry.count) or 0)
            end
        end
        check("[11] 20 units stay in the bags, 6 are mailed -- no row sends 26",
            kept == 20 and mailed["Nocturne Shadowglide"] == 6
            and countOf(rows, function(r) return (tonumber(r.sendCount) or 0) > 6 end) == 0,
            kept .. "/" .. tostring(mailed["Nocturne Shadowglide"]))
        check("[11] ...every unit is in exactly one row (20 stay + 6 sent = 26)",
            kept + (mailed["Nocturne Shadowglide"] or 0) == 26)
        -- QM-097: 6 to give against 14 + 5 needed: the floor stays 13 short and
        -- the mail row says so (Nocturne is the only one who gets anything).
        local mailRow
        for _, r in ipairs(rows) do
            if r.verdict == "mail" and r.to == "Nocturne Shadowglide" then mailRow = r end
        end
        check("[11] QM-097: ...and the half-filled floor says so (13 short of what's needed)",
            mailRow and mailRow.reason == "Everyone needs 20 (13 short of what's needed, send 6)",
            mailRow and tostring(mailRow.reason))
        check("[11] the 6 go to the biggest shortfall (Nocturne) and nobody else",
            mailed["Brinwen Stonecursed"] == nil and mailed["Amelia Bankerson"] == nil,
            tostring(mailed["Brinwen Stonecursed"]))
        check("[11] the override did not take the lot: no row says 'You set this'",
            countOf(rows, function(r) return r.reason == "You set this" end) == 0)
        check("[11] ...and the mail override is not counted as skipped",
            ns.Judge.SkipCount() == 0, ns.Judge.SkipCount())
        local dump = ns.Debug.Build()
        check("[11] /fac debug shows no 'mail 26x' / 'mail 20x' row",
            not has(dump, "mail 26x") and not has(dump, "mail 20x"))
        check("[11] ...and shows the 'mail 6x' to Nocturne plus the 20 that stay",
            has(dump, "mail 6x") and has(dump, "-> Nocturne Shadowglide")
            and has(dump, "keep 6x") and has(dump, "keep 14x"), "")
        check("[11] one fill line, naming Nocturne only",
            countOf(chat, function(l) return has(l, "Fill goes to Nocturne") end) == 1,
            table.concat(chat, " | "))

        -- The negative: a KEEP override is the player's call -- nothing is mailed.
        ns.Judge:SetOverride(2589, "keep")
        local okK, again = pcall(ns.Judge.Verdicts, ns.Judge)
        local krows = clothRows(okK and again or {})
        check("[11] a keep override still stands: nothing is mailed",
            okK == true and #krows == 2
            and countOf(krows, function(r) return r.verdict == "mail" end) == 0
            and krows[1].reason == "You set this", #krows)
        check("[11] ...and both rows are counted as skipped",
            ns.Judge.SkipCount() == 2, ns.Judge.SkipCount())
        -- QM-101: the floor that produced those zero mail rows is BLOCKED, not
        -- short -- the one fact the row hint, the Settings column and /fac
        -- debug read (Judge.FloorStatus). A blocked floor is never a shortfall.
        local blockedStatus = ns.Judge.FloorStatus(2589)
        check("[11] QM-101: the floor is blocked by the player's keep, not short",
            blockedStatus ~= nil and blockedStatus.floor == 20
            and blockedStatus.blocked == "override" and ns.Judge.skipped.override == 2,
            blockedStatus and tostring(blockedStatus.blocked))
        ns.Judge:ClearOverride(2589)
        local okC, clearRows = pcall(ns.Judge.Verdicts, ns.Judge)
        check("[11] QM-101: override cleared -> the floor acts again, units are queued",
            okC == true and ns.Judge.FloorStatus(2589).blocked == nil
            and countOf(clothRows(clearRows or {}),
                function(r) return r.verdict == "mail" end) == 1,
            "")
    end

    -- ================================================================== 12
    -- QM-022: nobody is short. The floor keeps its 20 here and the surplus goes to
    -- the PLAYER's own mail target -- not to the bank alt, which is where 0.20.0
    -- would have sent it.
    reset()
    do
        local chat = {}
        override("UnitName", function() return "Brigid", nil end)
        buildWorld({ [1] = { id = 2589, count = 30 } }, chat)
        plantSyndicator(function()
            return spread({ person("Amelia", 100, 0, 0), person("Nocturne", 100, 0, 0),
                person("Coppergate", 0, 0, 0) })
        end, { chars = { "Amelia-Forever-Test", "Nocturne-Forever-Test", "Coppergate-Forever-Test" } })
        local ns = loadFresh(files)
        ns.Alts:Set("bank", "Coppergate")
        ns.Judge:SetMinimum(2589, 20)
        check("[12] the player's mail override is stored",
            ns.Judge:SetOverride(2589, "mail", "Amelia") == true)
        local roster = ns.Synd.Short(2589, 20)
        -- QM-096: the bank alt holds 0, i.e. short 20 on paper -- and is still
        -- NOT a recipient: he is the surplus sink. The roster is empty.
        check("[12] positive control: the bank alt is short on paper yet not on the roster",
            type(roster) == "table" and #roster == 0,
            type(roster) == "table" and #roster or tostring(roster))
        -- The exclusion is the bank role and it is conditional: clear the role
        -- and the same fixture names Coppergate again.
        ns.Alts:Set("bank", nil)
        local rawRoster = ns.Synd.Short(2589, 20)
        check("[12] ...and with no bank alt the same fixture names him",
            type(rawRoster) == "table" and #rawRoster == 1
            and rawRoster[1].name == "Coppergate" and rawRoster[1].short == 20,
            type(rawRoster) == "table" and #rawRoster or tostring(rawRoster))
        ns.Alts:Set("bank", "Coppergate")
        local okV, verdicts = pcall(ns.Judge.Verdicts, ns.Judge)
        check("[12] judging does not throw", okV == true, tostring(verdicts))
        local rows = clothRows(okV and verdicts or {})
        local mailed = unitsByTo(rows)
        check("[12] the 10 over the floor go to the override's toon (Amelia)",
            mailed["Amelia"] == 10, tostring(mailed["Amelia"]))
        check("[12] ...and NOT to the bank alt", mailed["Coppergate"] == nil,
            tostring(mailed["Coppergate"]))
        local kept = 0
        for _, r in ipairs(rows) do
            if r.verdict == "keep" then kept = kept + (tonumber(r.units) or tonumber(r.entry.count) or 0) end
        end
        check("[12] the floor's 20 stay here", kept == 20, kept)
        check("[12] the surplus row says whose target took it",
            (function()
                for _, r in ipairs(rows) do
                    if r.verdict == "mail" then return has(r.floorHint, "your mail target") end
                end
                return false
            end)(), "")
        check("[12] the fill line goes to Amelia, not the bank alt",
            has(ns.Judge:FillLine(rows) or "", "Fill goes to Amelia"),
            tostring(ns.Judge:FillLine(rows)))
    end

    out(("\n%d passed, %d failed"):format(passes, failures))
    if failures > 0 then error("qm020b failures: " .. failures) end
end

_G.RUN = run
