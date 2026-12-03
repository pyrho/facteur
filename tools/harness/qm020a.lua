-- qm020a.lua -- QM-020a evidence: the per-item FLOOR ("every character should
-- hold at least X of this item") -- storage, application in the Judge, the
-- read-only "who is short" query, and one /fac debug line.
-- Run AFTER harness.lua (it uses that strict widget/API stub); it replaces RUN:
--
--   node run.js <addonDir> harness.lua qm020a.lua
--
-- What the card asks for, one block each:
--   [1] storage: SetMinimum / Minimum / ClearMinimum / MinimumCount, floor( ),
--       numeric strings accepted, <= 0 clears, a non-numeric id or count is
--       refused with a reason and writes nothing.
--   [2] a floor keeps the first X units in bag order and mails the rest to the
--       bank alt with the cap's own row fields (sendCount / keepCount), and the
--       delivery Mail:Fill would build carries exactly that many units.
--   [3] a whole stack past the floor is sent whole, and its reason names the
--       amount being sent.
--   [4] one stack straddling the floor: keep part, send part.
--   [5] floor vs cap on the same item: the FLOOR wins, the reason says
--       "overrides keep N", and the notice is printed ONCE per session.
--   [6] on the bank alt nothing is mailed and no floor is enforced.
--   [7] Syndicator absent: Short() -> nil, "syndicator off" (NOT {}) and not one
--       ns.Call error or miss moves.
--   [8] Short(): held = bags + bank + mail (equipped/auctions excluded), the
--       shortfall arithmetic, the sort (biggest shortfall first, then name),
--       names from Syndicator.API.GetAllCharacters (realm stripped, deduped).
--   [9] ...and the fallback character list when GetAllCharacters is absent.
--  [10] /fac debug carries the minimums line with the numbers in it.
--  [11] QM-020e: a floor never routes a soulbound row, a quest row or a row the
--       player classified -- and still routes the ordinary row beside them.
--  [12] QM-020e: the same guard holds for the keep cap, which had the same hole.
--  [13] QM-020f: the straddle boundary -- stack edge ON the floor and ONE past it.
--  [14] QM-020f: a THROWING Syndicator API: Short() is nil + reason, never {}.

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

local function has(text, needle) return type(text) == "string" and text:find(needle, 1, true) ~= nil end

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

--- Plant Syndicator's read-only API. `answer` is called as answer(itemID).
--- opts.chars is what GetAllCharacters() returns (absent -> the function is
--- not on the API at all, which is the fallback case).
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
        [2318] = "Light Leather", [2000] = "Sealed Letter" }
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
                isLocked = st.locked == true, hyperlink = link(st.id),
                -- QM-020e fixtures: the two bag-side flags Scan reads.
                isBound = st.bound == true, questID = st.questID }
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

--- Run fn and report whether the ns.Call counters (errors and misses) moved.
local function quietRun(ns, fn)
    local before = ns.CallStats()
    local e0, m0 = before.errors, before.missing
    local ok, err = pcall(fn)
    local after = ns.CallStats()
    local dE, dM = after.errors - e0, after.missing - m0
    return dE == 0 and dM == 0 and ok, ("%+d errors %+d misses%s"):format(dE, dM,
        ok and "" or (" (threw: " .. tostring(err) .. ")"))
end

--- A synthetic row, for walking ApplyKeepCounts over an exact stack shape.
local function row(id, count, bag, slot)
    return { verdict = "mail", reason = "bank alt", to = "Coppergate",
        entry = { bag = bag or 0, slot = slot or 1, itemID = id, count = count,
            name = "Linen Cloth",
            link = ("|cff9d9d9d|Hitem:%d::::::::::|h[Linen Cloth]|h|r"):format(id) } }
end

local function clothRows(rows)
    local list = {}
    for _, r in ipairs(rows) do if r.entry.itemID == 2589 then list[#list + 1] = r end end
    return list
end

--- The row judged for one item id, or nil.
local function byItem(rows, id)
    for _, r in ipairs(rows) do if r.entry.itemID == id then return r end end
end

-- ------------------------------------------------------------------- cases

local function run(files)
    -- ================================================================== 1
    -- Storage: set / clear / count, and the refusals.
    reset()
    do
        local chat = {}
        buildWorld({}, chat)
        local ns = loadFresh(files)
        local J = ns.Judge

        check("[1] no floor to start with", J:Minimum(2589) == nil and J:MinimumCount() == 0,
            tostring(J:Minimum(2589)))
        check("[1] SetMinimum stores a positive integer", J:SetMinimum(2589, 8) == true
            and J:Minimum(2589) == 8 and J:MinimumCount() == 1,
            tostring(J:Minimum(2589)))
        check("[1] the floor lands in ns.db.minPerToon",
            type(ns.db.minPerToon) == "table" and ns.db.minPerToon[2589] == 8,
            type(ns.db.minPerToon) == "table" and tostring(ns.db.minPerToon[2589]))
        check("[1] a fractional count floors", J:SetMinimum(2589, 8.9) == true and J:Minimum(2589) == 8,
            tostring(J:Minimum(2589)))
        check("[1] numeric strings are accepted", J:SetMinimum("2770", "3") == true
            and J:Minimum(2770) == 3, tostring(J:Minimum(2770)))
        check("[1] a count of 0 clears", J:SetMinimum(2770, 0) == true and J:Minimum(2770) == nil,
            tostring(J:Minimum(2770)))
        J:SetMinimum(2589, -5)
        check("[1] a negative count clears too", J:Minimum(2589) == nil and J:MinimumCount() == 0,
            tostring(J:Minimum(2589)))
        local okId, whyId = J:SetMinimum("cloth", 4)
        check("[1] a non-numeric item id is refused with a reason",
            okId == false and type(whyId) == "string", tostring(okId) .. "/" .. tostring(whyId))
        local okN, whyN = J:SetMinimum(2589, "many")
        check("[1] a non-numeric count is refused with a reason",
            okN == false and type(whyN) == "string" and J:Minimum(2589) == nil,
            tostring(okN) .. "/" .. tostring(whyN))
        J:SetMinimum(2589, 4)
        check("[1] ClearMinimum drops it", J:ClearMinimum(2589) == true and J:MinimumCount() == 0)
        check("[1] the cap API is untouched by the floor API",
            J:KeepCount(2589) == nil and J:SetKeepCount(2589, 6) == true,
            tostring(J:KeepCount(2589)))
        J:ClearKeepCount(2589)
    end

    -- ================================================================== 2
    -- Two 6-stacks, floor 8: the first stays whole, the second keeps 2 and
    -- mails 4. The delivery Mail:Fill would build carries those 4 units.
    reset()
    do
        local chat = {}
        buildWorld({ [1] = { id = 2589, count = 6 }, [2] = { id = 2589, count = 6 } }, chat)
        local ns = loadFresh(files)
        ns.Alts:Set("bank", "Coppergate")
        ns.Judge:SetMinimum(2589, 8)
        local rows = clothRows(ns.Judge:Verdicts())
        -- QM-021: a floor works per ITEM and every unit sits in exactly one row:
        -- the whole first stack, the 2 that stay of the second, the 4 that go.
        check("[2] the item is judged as three rows (whole keep, partial keep, mail)",
            #rows == 3, #rows)
        check("[2] the first stack stays whole with the floor reason",
            rows[1] and rows[1].verdict == "keep" and rows[1].reason == "Everyone needs 8"
            and rows[1].sendCount == nil,
            rows[1] and (rows[1].verdict .. "/" .. tostring(rows[1].reason)))
        check("[2] the second stack keeps 2 here (a keep row of 2 units)",
            rows[2] and rows[2].verdict == "keep" and rows[2].units == 2
            and rows[2].keepCount == 2 and rows[2].reason == "Everyone needs 8 (you keep 2)",
            rows[2] and ("%s/%s/%s"):format(tostring(rows[2].verdict),
                tostring(rows[2].units), tostring(rows[2].reason)))
        check("[2] ...and sends 4 (one mail row, 4 units)",
            rows[3] and rows[3].verdict == "mail" and rows[3].to == "Coppergate"
            and rows[3].sendCount == 4 and rows[3].reason == "Everyone needs 8 (send 4)",
            rows[3] and ("%s/%s/%s"):format(tostring(rows[3].verdict),
                tostring(rows[3].sendCount), tostring(rows[3].reason)))
        check("[2] every row carries the floor value (QM-020b/c read it)",
            rows[1] and rows[1].floor == 8 and rows[2] and rows[2].floor == 8
            and rows[3] and rows[3].floor == 8,
            rows[3] and tostring(rows[3].floor))
        local to, items = ns.Judge:FirstDelivery()
        check("[2] the delivery carries exactly the surplus (4 of a 6-stack, split)",
            to == "Coppergate" and items and #items == 1 and items[1].count == 4
            and items[1].stackCount == 6 and items[1].split == true,
            to and items and items[1] and ("%s/%s/%s"):format(tostring(to),
                tostring(items[1].count), tostring(items[1].split)))
        local mailed = countOf(ns.Judge.last and ns.Judge.last.rows or {},
            function(r) return r.verdict == "mail" end)
        check("[2] exactly one row of the whole scan is queued for mail", mailed == 1, mailed)
    end

    -- ================================================================== 3
    -- Floor 6 with two 6-stacks: the first stays, the second is ALL surplus and
    -- its reason names the amount being sent.
    reset()
    do
        local chat = {}
        buildWorld({ [1] = { id = 2589, count = 6 }, [2] = { id = 2589, count = 6 } }, chat)
        local ns = loadFresh(files)
        ns.Alts:Set("bank", "Coppergate")
        ns.Judge:SetMinimum(2589, 6)
        local rows = clothRows(ns.Judge:Verdicts())
        check("[3] the first stack fills the floor exactly",
            rows[1] and rows[1].verdict == "keep" and rows[1].reason == "Everyone needs 6",
            rows[1] and tostring(rows[1].reason))
        check("[3] the second stack is all surplus, whole-stack sendCount",
            rows[2] and rows[2].verdict == "mail" and rows[2].sendCount == 6
            and rows[2].keepCount == nil,
            rows[2] and ("%s/%s"):format(tostring(rows[2].sendCount), tostring(rows[2].keepCount)))
        check("[3] its reason names the amount being sent",
            rows[2] and rows[2].reason == "Everyone needs 6 (send 6)",
            rows[2] and tostring(rows[2].reason))
    end

    -- ================================================================== 4
    -- One 47 stack, floor 20: keep 20, send 27 (the cap's own split shape).
    reset()
    do
        local chat = {}
        buildWorld({}, chat)
        local ns = loadFresh(files)
        ns.Alts:Set("bank", "Coppergate")
        ns.Judge:SetMinimum(2589, 20)
        local rows = { row(2589, 47) }
        ns.Judge:ApplyKeepCounts(rows)
        check("[4] a straddling stack keeps 20 and mails 27 (two rows: keep 20, mail 27)",
            #rows == 2 and rows[1].verdict == "keep" and rows[1].units == 20
            and rows[1].keepCount == 20
            and rows[2].verdict == "mail" and rows[2].sendCount == 27,
            ("%s rows/%s/%s"):format(#rows, tostring(rows[1].verdict), tostring(rows[1].units)))
        check("[4] ...with the straddle reasons",
            rows[1].reason == "Everyone needs 20 (you keep 20)"
            and rows[2].reason == "Everyone needs 20 (send 27)",
            tostring(rows[1].reason) .. " | " .. tostring(rows[2].reason))
        local to, items = ns.Judge:FirstDeliveryFrom(rows)
        check("[4] the delivery splits the stack",
            to == "Coppergate" and items and items[1].count == 27 and items[1].split == true,
            items and items[1] and tostring(items[1].count))
    end

    -- ================================================================== 5
    -- Floor and cap on the same item: the floor wins, once-noticed per session.
    reset()
    do
        local chat = {}
        buildWorld({ [1] = { id = 2589, count = 47 }, [2] = { id = 2589, count = 1 } }, chat)
        local ns = loadFresh(files)
        ns.Alts:Set("bank", "Coppergate")
        ns.Judge:SetKeepCount(2589, 6)
        ns.Judge:SetMinimum(2589, 20)
        local rows = clothRows(ns.Judge:Verdicts())
        check("[5] two cloth stacks judged as two rows (the 20 that stay, the 28 that go)", #rows == 2, #rows)
        check("[5] the floor wins over the cap: 47 -> keep 20 ...",
            rows[1] and rows[1].verdict == "keep" and rows[1].units == 20
            and rows[1].keepCount == 20,
            rows[1] and (("%s/%s"):format(tostring(rows[1].verdict), tostring(rows[1].units))))
        check("[5] ...and send 27 + the 1-stack = one mail row of 28, two stacks",
            rows[2] and rows[2].verdict == "mail" and rows[2].sendCount == 28
            and rows[2].parts and #rows[2].parts == 2 and rows[2].parts[1].count == 27
            and rows[2].parts[2].count == 1,
            rows[2] and tostring(rows[2].sendCount))
        check("[5] the reason says it overrides the keep cap",
            rows[1] and has(rows[1].reason, "Everyone needs 20") and has(rows[1].reason, "overrides keep 6"),
            rows[1] and tostring(rows[1].reason))
        check("[5] the mail row (already past the floor) still says so",
            rows[2] and has(rows[2].reason, "send 28")
            and has(rows[2].reason, "overrides keep 6"),
            rows[2] and tostring(rows[2].reason))
        local notices = countOf(chat, function(line) return has(line, "the keep cap 6 is ignored") end)
        check("[5] the notice is printed ONCE for two rows, not per row", notices == 1, notices)
        local before = #chat
        ns.Judge:Verdicts()
        notices = countOf(chat, function(line) return has(line, "the keep cap 6 is ignored") end)
        check("[5] ...and once per session: a rescan prints nothing new",
            notices == 1 and #chat >= before, ("%d notices, %d new lines"):format(notices, #chat - before))
        -- A cap-only row must not look like a floor row to the next card.
        ns.Judge:ClearMinimum(2589)
        -- QM-020f: B6 (the floor router handed a cap-only row) throws here;
        -- say so by name instead of ending the suite with a RUN error.
        local okCap, capVerdicts = pcall(ns.Judge.Verdicts, ns.Judge)
        check("[5] judging a cap-only list does not throw", okCap == true, tostring(capVerdicts))
        local capOnly = clothRows(okCap and capVerdicts or {})
        check("[5] a cap-only row carries no floor value",
            capOnly[1] and capOnly[1].floor == nil and capOnly[1].verdict == "mail"
            and capOnly[1].reason == "Keep 6, mail 41",
            capOnly[1] and (tostring(capOnly[1].floor) .. "/" .. tostring(capOnly[1].reason)))
    end

    -- ================================================================== 6
    -- QM-022: ON the bank alt the floor means the same thing -- keep N here, the
    -- rest is surplus. With Syndicator off nobody can be checked, so the 4 over
    -- the floor stay too and the row says why.
    reset()
    do
        local chat = {}
        buildWorld({ [1] = { id = 2589, count = 6 }, [2] = { id = 2589, count = 6 } }, chat)
        local ns = loadFresh(files)
        ns.Alts:Set("bank", "Nocturne Shadowglide")
        ns.Judge:SetMinimum(2589, 8)
        local rows = clothRows(ns.Judge:Verdicts())
        check("[6] the bank alt holds its own floor: 8 of 12 stay",
            #rows == 2 and rows[1].verdict == "keep" and rows[2].verdict == "keep",
            ("%s/%s"):format(tostring(rows[1] and rows[1].verdict), tostring(rows[2] and rows[2].verdict)))
        check("[6] ...the first stack fills it whole, the second keeps its last 2 + the 4 nobody can take",
            rows[1] and rows[1].reason == "Everyone needs 8"
            and rows[2] and rows[2].verdict == "keep" and rows[2].units == nil
            and rows[2].entry.count == 6,
            rows[2] and (tostring(rows[2].reason) .. "/" .. tostring(rows[2].units)))
        check("[6] ...nothing of this item is queued for mail",
            rows[1] and rows[1].to == nil and rows[2] and rows[2].to == nil)
        check("[6] ...and the row over the floor says the surplus stays",
            rows[2] and has(rows[2].reason, "(stays here)"), rows[2] and tostring(rows[2].reason))
    end

    -- ================================================================== 7
    -- Syndicator absent: nil + reason (never an empty table), counters still.
    reset()
    do
        local chat = {}
        buildWorld({ [1] = { id = 2589, count = 6 } }, chat)
        local ns = loadFresh(files)
        local list, why = ns.Synd.Short(2589, 20)
        check("[7] Short() says nil, not an empty table", list == nil, type(list))
        check("[7] ...and why: \"syndicator off\"", why == "syndicator off", tostring(why))
        local quiet, detail = quietRun(ns, function() ns.Synd.Short(2589, 20) end)
        check("[7] asking moves no ns.Call error or miss", quiet, detail)
        check("[7] the absent API is never recorded as a miss",
            ns.CallStats().missingNames["Syndicator.API.GetInventoryInfoByItemID"] == nil
            and ns.CallStats().missingNames["Syndicator.API.GetAllCharacters"] == nil,
            tostring(ns.CallStats().missing))
        local badList, badWhy = ns.Synd.Short(2589, 0)
        check("[7] a non-positive minimum is refused too", badList == nil and badWhy == "no minimum",
            tostring(badWhy))
    end

    -- ================================================================== 8
    -- Short(): arithmetic, ordering, and the names Syndicator itself reports.
    reset()
    do
        local chat = {}
        buildWorld({}, chat)
        -- Amelia: bags 2 + bank 3 + mail 1 = 6 (equipped 99 must not count).
        -- Coppergate: 20, so not short of 10. Brinwen: no record at all = 0.
        plantSyndicator(function()
            return spread({ person("Amelia", 2, 3, 1, 99), person("Coppergate", 20, 0, 0) })
        end, { chars = { "Brinwen-Forever-Test", "Amelia-Forever-Test", "Coppergate-Forever-Test" } })
        local ns = loadFresh(files)
        ns.db.known = ns.db.known or {}
        ns.db.known["Amelia Bankerson"] = true   -- the same toon, spelled long
        local list, why = ns.Synd.Short(2589, 10)
        check("[8] a list, not nil", type(list) == "table" and why == nil, tostring(why))
        check("[8] only the short characters are listed", #list == 2, #list)
        check("[8] the realm is stripped off GetAllCharacters' names",
            list[1] and list[1].name == "Brinwen", list[1] and list[1].name)
        check("[8] a character with no record counts as holding 0",
            list[1] and list[1].held == 0 and list[1].short == 10,
            list[1] and ("%s/%s"):format(tostring(list[1].held), tostring(list[1].short)))
        check("[8] held = bags + bank + mail, equipped excluded",
            list[2] and list[2].name == "Amelia" and list[2].held == 6 and list[2].short == 4,
            list[2] and ("%s/%s/%s"):format(tostring(list[2].name), tostring(list[2].held),
                tostring(list[2].short)))
        check("[8] sorted by shortfall, biggest first", list[1].short > list[2].short,
            ("%d/%d"):format(list[1].short, list[2].short))
        check("[8] one entry per toon, however many spellings are known",
            countOf(list, function(r) return r.name:lower():match("^amelia") ~= nil end) == 1)
        check("[8] a character already at the floor is not short",
            countOf(list, function(r) return r.name == "Coppergate" end) == 0)
        local quiet, detail = quietRun(ns, function() ns.Synd.Short(2589, 10) end)
        check("[8] reading the short list moves no ns.Call counter", quiet, detail)

        -- Ties break on the name, ascending.
        ns.db.known = { Brinwen = true, Demetrius = true }
        ns.Synd.Invalidate()
        local tie = ns.Synd.Short(2589, 10)
        check("[8] equal shortfalls sort by name", tie[1] and tie[2]
            and tie[1].name == "Brinwen" and tie[2].name == "Demetrius",
            tie[1] and (tostring(tie[1].name) .. "/" .. tostring(tie[2] and tie[2].name)))
    end

    -- ================================================================== 9
    -- No GetAllCharacters: the names Facteur already knows answer.
    reset()
    do
        local chat = {}
        buildWorld({}, chat)
        plantSyndicator(function() return spread({ person("Coppergate", 3, 0, 0) }) end)
        local ns = loadFresh(files)
        ns.Alts:Set("bank", "Coppergate")          -- ns.db.roles
        -- QM-096: Coppergate is in db.known TOO, so the exclusion is observable
        -- in both directions -- once the bank role is set he disappears from the
        -- short list, and Short applies that policy to the raw roster (KnownNames
        -- still carries the role name; Short is its only consumer).
        ns.db.known = { Brinwen = true, Coppergate = true }   -- ns.db.known
        -- QM-046: a leftover db.gold key is NOT a name source any more (the
        -- gold ledger is gone). It is kept here on purpose, to prove it is
        -- ignored rather than resurrected.
        ns.db.gold = { Demetrius = { copper = 500 } }
        local list, why = ns.Synd.Short(2589, 5)
        check("[9] the fallback list still answers", type(list) == "table" and why == nil,
            tostring(why))
        check("[9] known answers and the bank alt is skipped", #list == 1, #list)
        check("[9] ...so the only short name is the non-bank one",
            list[1] and list[1].name == "Brinwen" and list[1].short == 5,
            list[1] and ("%s/%s"):format(tostring(list[1].name), tostring(list[1].short)))
        -- The exclusion is the bank ROLE and it is conditional: clear the role
        -- and the same fixture names Coppergate again, ordering intact.
        ns.Alts:Set("bank", nil)
        local raw = ns.Synd.Short(2589, 5)
        check("[9] with no bank alt the same fixture names him again", #raw == 2, #raw)
        check("[9] ordering: the one at zero by name, then the one holding 3",
            raw[1] and raw[1].name == "Brinwen" and raw[2] and raw[2].name == "Coppergate"
            and raw[2].short == 2,
            raw[2] and ("%s/%s"):format(tostring(raw[2].name), tostring(raw[2].short)))
        check("[9] ...and the stale gold key still does not",
            countOf(raw, function(e) return e.name == "Demetrius" end) == 0)
        ns.Alts:Set("bank", "Coppergate")
    end

    -- ================================================================== 10
    -- /fac debug: one minimums line, with the floor and the shortfall in it.
    reset()
    do
        local chat = {}
        buildWorld({ [1] = { id = 2589, count = 6 } }, chat)
        plantSyndicator(function() return spread({ person("Amelia", 2, 0, 0) }) end,
            { chars = { "Amelia-Forever-Test" } })
        local ns = loadFresh(files)
        ns.Judge:SetMinimum(2589, 8)
        ns.Judge:Verdicts()
        local dbg = ns.Debug.Build()
        check("[10] the dump has a minimums section", has(dbg, "minimums   : 1 set"),
            "no minimums line")
        check("[10] ...with the item, the floor and the shortfall",
            has(dbg, "Linen Cloth x8: short Amelia +6"),
            (dbg:match("minimums   : ([^\n]*)") or "?"))
        check("[10] it sits between keep and scan",
            (dbg:find("\nminimums   :", 1, true) or 0) > (dbg:find("\nkeep       :", 1, true) or 0)
            and (dbg:find("\nminimums   :", 1, true) or 0) < (dbg:find("\nscan       :", 1, true) or 1),
            "section order")
        local lines = {}
        for l in (dbg .. "\n"):gmatch("([^\n]*)\n") do lines[#lines + 1] = l end
        check("[10] exactly one line for the section",
            countOf(lines, function(l) return has(l, "minimums   :") end) == 1,
            #lines .. " lines")

        -- Syndicator off: the line still exists and says why it cannot answer.
        reset()
        local chat2 = {}
        buildWorld({}, chat2)
        local ns2 = loadFresh(files)
        ns2.Judge:SetMinimum(2589, 8)
        local dbg2 = ns2.Debug.Build()
        check("[10] with Syndicator off the line says so",
            has(dbg2, "Linen Cloth x8: short syndicator off"),
            (dbg2:match("minimums   : ([^\n]*)") or "?"))
        check("[10] ...and reading the dump still moves no ns.Call counter",
            ns2.CallStats().missing == 0 and ns2.CallStats().errors == 0,
            ("%d errors, %d missing"):format(ns2.CallStats().errors, ns2.CallStats().missing))
    end

    -- ================================================================== 11
    -- QM-020e: the floor must not route a soulbound row, a quest row or a row
    -- the PLAYER classified (right-click / drag onto a header). The control row
    -- is the proof that the guard did not simply switch the floor off.
    reset()
    do
        local chat = {}
        buildWorld({
            [1] = { id = 2589, count = 3, bound = true },    -- soulbound
            [2] = { id = 2000, count = 3, questID = 40001 }, -- quest item
            [3] = { id = 2770, count = 3 },                  -- player set: vendor
            [4] = { id = 765,  count = 3 },                  -- unbound control
        }, chat)
        local ns = loadFresh(files)
        ns.Alts:Set("bank", "Coppergate")
        ns.db.overrides = { [2770] = { verdict = "vendor" } }
        for _, id in ipairs({ 2589, 2000, 2770, 765 }) do ns.Judge:SetMinimum(id, 2) end
        local rows = ns.Judge:Verdicts()
        local bound, quest, over, control = byItem(rows, 2589), byItem(rows, 2000),
            byItem(rows, 2770), byItem(rows, 765)
        check("[11] a soulbound row keeps keep/Soulbound under a floor",
            bound and bound.verdict == "keep" and bound.reason == "Soulbound",
            bound and (tostring(bound.verdict) .. "/" .. tostring(bound.reason)))
        check("[11] ...with no floor, send or keep fields left on it",
            bound and bound.floor == nil and bound.sendCount == nil and bound.keepCount == nil,
            bound and ("%s/%s/%s"):format(tostring(bound.floor),
                tostring(bound.sendCount), tostring(bound.keepCount)))
        check("[11] a quest row keeps keep/Quest item under a floor",
            quest and quest.verdict == "keep" and quest.reason == "Quest item",
            quest and (tostring(quest.verdict) .. "/" .. tostring(quest.reason)))
        check("[11] ...with no floor, send or keep fields left on it",
            quest and quest.floor == nil and quest.sendCount == nil and quest.keepCount == nil,
            quest and ("%s/%s/%s"):format(tostring(quest.floor),
                tostring(quest.sendCount), tostring(quest.keepCount)))
        check("[11] a player-set vendor row keeps vendor/You set this",
            over and over.verdict == "vendor" and over.reason == "You set this",
            over and (tostring(over.verdict) .. "/" .. tostring(over.reason)))
        check("[11] ...and is never queued for mail",
            over and over.to == nil and over.sendCount == nil and over.floor == nil,
            over and ("%s/%s/%s"):format(tostring(over.to),
                tostring(over.sendCount), tostring(over.floor)))
        -- Positive control: an ordinary row in the same scan still gets the floor.
        -- QM-021: the floor writes a keep row (the 2 that stay) AND a mail row
        -- (the 1 that goes) for this stack, so the control is its MAIL row.
        local controlMail
        for _, r in ipairs(rows) do
            if r.entry.itemID == 765 and r.verdict == "mail" then controlMail = r end
        end
        check("[11] an ordinary row on the same list still becomes mail (control)",
            controlMail and controlMail.to == "Coppergate"
            and controlMail.sendCount == 1 and control.keepCount == 2
            and controlMail.reason == "Everyone needs 2 (send 1)"
            and control.reason == "Everyone needs 2 (you keep 2)",
            controlMail and ("%s/%s/%s"):format(tostring(controlMail.verdict),
                tostring(controlMail.sendCount), tostring(controlMail.reason)))
        check("[11] the three skips are counted, one per rule",
            ns.Judge.SkipCount() == 3 and ns.Judge.skipped.bound == 1
            and ns.Judge.skipped.quest == 1 and ns.Judge.skipped.override == 1,
            ("total=%s bound=%s quest=%s override=%s"):format(tostring(ns.Judge.SkipCount()),
                tostring(ns.Judge.skipped.bound), tostring(ns.Judge.skipped.quest),
                tostring(ns.Judge.skipped.override)))
        local dbg = ns.Debug.Build()
        check("[11] /fac debug says skipped=3 on the one minimums line",
            has(dbg, "minimums   : 4 set") and has(dbg, "skipped=3"),
            (dbg:match("minimums   : ([^\n]*)") or "?"))
    end

    -- ================================================================== 12
    -- QM-020e: the 0.19.5 keep cap had the same hole. A bound row must not read
    -- "Keep 1, mail 2" either, and the cap must still apply to its neighbour.
    reset()
    do
        local chat = {}
        buildWorld({
            [1] = { id = 2589, count = 3, bound = true },
            [2] = { id = 2000, count = 3, questID = 40001 },
            [3] = { id = 2770, count = 3 },
            [4] = { id = 765,  count = 3 },
        }, chat)
        local ns = loadFresh(files)
        ns.Alts:Set("bank", "Coppergate")
        ns.db.overrides = { [2770] = { verdict = "vendor" } }
        for _, id in ipairs({ 2589, 2000, 2770, 765 }) do ns.Judge:SetKeepCount(id, 1) end
        -- QM-020f: a throw here (B6: the floor router handed a cap row) must be
        -- a named FAIL, not a RUN error that ends the whole suite.
        local okV, verdicts = pcall(ns.Judge.Verdicts, ns.Judge)
        check("[12] judging a list with a keep cap does not throw", okV == true, tostring(verdicts))
        local rows = okV and verdicts or {}
        local bound, quest, over, control = byItem(rows, 2589), byItem(rows, 2000),
            byItem(rows, 2770), byItem(rows, 765)
        check("[12] a soulbound row survives a keep cap",
            bound and bound.verdict == "keep" and bound.reason == "Soulbound"
            and bound.sendCount == nil,
            bound and (tostring(bound.verdict) .. "/" .. tostring(bound.reason)
                .. "/" .. tostring(bound.sendCount)))
        check("[12] a quest row survives a keep cap",
            quest and quest.verdict == "keep" and quest.reason == "Quest item"
            and quest.sendCount == nil,
            quest and (tostring(quest.verdict) .. "/" .. tostring(quest.reason)))
        check("[12] a player-set row survives a keep cap",
            over and over.verdict == "vendor" and over.reason == "You set this"
            and over.sendCount == nil,
            over and (tostring(over.verdict) .. "/" .. tostring(over.reason)))
        check("[12] the ordinary row still gets the cap (control)",
            control and control.verdict == "mail" and control.to == "Coppergate"
            and control.sendCount == 2 and control.keepCount == 1
            and control.reason == "Keep 1, mail 2",
            control and (tostring(control.verdict) .. "/" .. tostring(control.reason)))
    end

    -- ================================================================== 13
    -- QM-020f: the straddle boundary. [3] and [4] only used stacks whose edge
    -- sat 6 or 27 units away from the floor, so `already + count > floor`
    -- could drift by one (A1: `> floor + 1`) and stay green. These cases put
    -- the stack edge ON the floor and ONE past it.
    reset()
    do
        local chat = {}
        buildWorld({ [1] = { id = 2589, count = 7 } }, chat)
        local ns = loadFresh(files)
        ns.Alts:Set("bank", "Coppergate")
        ns.Judge:SetMinimum(2589, 6)
        local rows = clothRows(ns.Judge:Verdicts())
        check("[13] one 7-stack, floor 6: keep 6 here, mail exactly 1 (floor + 1)",
            #rows == 2 and rows[1].verdict == "keep" and rows[1].units == 6
            and rows[1].keepCount == 6
            and rows[2].verdict == "mail" and rows[2].sendCount == 1 and rows[2].to == "Coppergate",
            ("%s rows/%s/%s"):format(#rows, tostring(rows[1] and rows[1].verdict),
                tostring(rows[2] and rows[2].sendCount)))
        check("[13] ...and its reasons say 'you keep 6' / 'send 1'",
            rows[1] and rows[1].reason == "Everyone needs 6 (you keep 6)"
            and rows[2] and rows[2].reason == "Everyone needs 6 (send 1)",
            rows[1] and tostring(rows[1].reason))
    end
    reset()
    do
        local chat = {}
        buildWorld({ [1] = { id = 2589, count = 4 }, [2] = { id = 2589, count = 3 } }, chat)
        local ns = loadFresh(files)
        ns.Alts:Set("bank", "Coppergate")
        ns.Judge:SetMinimum(2589, 6)
        local rows = clothRows(ns.Judge:Verdicts())
        check("[13] stacks 4+3, floor 6: the first stays whole",
            rows[1] and rows[1].verdict == "keep" and rows[1].sendCount == nil,
            rows[1] and tostring(rows[1].verdict))
        check("[13] ...the second keeps 2 and mails exactly 1 (the straddle is off by one if this is 0)",
            rows[2] and rows[2].verdict == "keep" and rows[2].units == 2 and rows[2].keepCount == 2
            and rows[3] and rows[3].verdict == "mail" and rows[3].sendCount == 1,
            rows[3] and ("%s/%s/%s"):format(tostring(rows[2].verdict), tostring(rows[3].verdict),
                tostring(rows[3].sendCount)))
    end
    reset()
    do
        local chat = {}
        buildWorld({ [1] = { id = 2589, count = 4 }, [2] = { id = 2589, count = 2 } }, chat)
        local ns = loadFresh(files)
        ns.Alts:Set("bank", "Coppergate")
        ns.Judge:SetMinimum(2589, 6)
        local rows = clothRows(ns.Judge:Verdicts())
        check("[13] stacks 4+2, floor 6 (holding exactly X): nothing is mailed",
            rows[1] and rows[2] and rows[1].verdict == "keep" and rows[2].verdict == "keep"
            and rows[1].sendCount == nil and rows[2].sendCount == nil,
            rows[2] and (tostring(rows[2].verdict) .. "/" .. tostring(rows[2].sendCount)))
    end

    -- ================================================================== 14
    -- QM-020f: Syndicator's API THROWS. [7] only covered the API being absent;
    -- Short() must give the same answer for a broken one: nil + the reason,
    -- never {} (which would read "nobody is short" and route the lot to the
    -- bank as if somebody had checked), and still no counter moves.
    reset()
    do
        local chat = {}
        buildWorld({ [1] = { id = 2589, count = 6 } }, chat)
        plantSyndicator(function() return spread({}) end,
            { throws = true, chars = { "Amelia-Forever-Test" } })
        local ns = loadFresh(files)
        local list, why
        local quiet, detail = quietRun(ns, function() list, why = ns.Synd.Short(2589, 6) end)
        check("[14] a throwing API: Short() is nil, not an empty table", list == nil, type(list))
        check("[14] ...and says why: \"syndicator off\"", why == "syndicator off", tostring(why))
        check("[14] ...and the throw moves no ns.Call error or miss", quiet, detail)
    end

    out(("\n%d passed, %d failed"):format(passes, failures))
    if failures > 0 then error("qm020a failures: " .. failures) end
end

_G.RUN = run
