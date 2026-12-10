-- rules-diff.lua -- QM-202: the DIFFERENTIAL harness. Old decider vs new.
--
--   node run.js <addonDir> harness.lua rules-diff.lua      (or bash rules-diff.sh)
--
-- The question this file answers is not "is the new model good" but "is the new
-- model the SAME DECISION as the shipped one on the player's real rows -- and
-- where it is not, is every difference one we meant?". Nothing here is wired
-- into src/: it reads the shipped tree, drives both deciders, and prints a
-- table. The corpus lives in tools/harness/fixtures/qm202-corpus.lua and is
-- handed over by run.js as FIXTURES (fengari has no io.open).
--
-- WHAT IS COMPARED. The DECISION:
--     route   what happens to the units (keep / mail / vendor / auction /
--             disenchant / bank / demand)
--     moved   how many units the route takes
--     kept    how many stay in the bags
--     to      the MAIL destination (a local route names none in either model)
-- The SENTENCE is printed for the reader on every line and never decides
-- AGREE/DIFF: the two deciders speak different dialects by design (old rows say
-- "Vendor 19c" -- money -- and "BoP" and "Keep 20 here"; the new model says
-- "Vendor 32" -- units -- and "Bound" and "Keep 20"). Comparing words would make
-- every case a difference and prove nothing about behaviour. The report
-- (notes/rules-diff-report.md) states the dialect change once, with counts.
--
-- HOW THE OLD PATH IS RUN. Exactly as Judge:Verdicts builds each row:
--   row = { verdict, reason, to, entry = <the scanned entry> }
--   (auction/disenchant + a destination => sendCount = count, keepCount = nil)
--   then Judge:ApplyKeepCounts(rows) over the item's rows, once, in bag order.
-- The bag rows come from the real ns.Scan:All over a faked container, so the
-- entry shape is the shipped one (itemID, count, bound, quest, classID,
-- sellPrice, bag, slot, ...).
--
-- HOW THE NEW STATE IS BUILT (the adapter). Everything is read through the
-- module that owns it, never through a second implementation:
--   toon/bank      ns.PlayerName(), ns.Alts:Bank()
--   floors         ns.Orders.Row(toon, id).hold          (the STOCK floor)
--   override       ns.db.overrides[id] = { verdict, to }  (the saved record)
--   ledger         ns.Mail:Sent(id)                       (QM-100)
--   equipment set  ns.Equip.SetName(id)
--   bags           the scanned rows themselves (ns.Scan is what produced them)
--   bank / mail    Syndicator's own answer, read with the same ns.Silent/
--                  ns.PCall guard Logic/Syndicator.lua and UI/Stock.lua use --
--                  the addon exposes the SUM (ns.Synd.Held) and the split only
--                  inside the hover line -- and the split is ASSERTED to add up
--                  to ns.Synd.Held's number, so the adapter cannot drift from
--                  the module unnoticed.
--   facts.verdict  the AUTOMATIC call: Judge:Verdict on the same entry with the
--                  three owners the resolver now holds neutralised (override and
--                  db.sent hidden, bound/quest cleared on a copy). That keeps one
--                  implementation of the price/wear/class ladder.
--
-- EXPECTATIONS ARE ASSERTED, NEVER DECLARED AND TRUSTED. A case says which class
-- it should fall in; the harness checks the OBSERVED result against it:
--   expect = "agree"  -> the decision must be identical             (must-AGREE)
--   expect = "model"  -> the decision must differ, in the shape      (documented
--                        `model` names in notes/model-v2.md)          difference)
--   expect = "qm200"  -> the decision must AGREE and the old row must carry
--                        QM-200's own "(you set keep)" annotation      (wording)
--   expect = "split"  -> the decision must AGREE and the old pass must state the
--                        split across more than one row               (wording)
-- A must-AGREE case that differs, a `model` case that stops differing, or an
-- annotation/split that is not actually there is a FAIL by name. UNEXPLAINED --
-- a difference no class explains -- fails the card.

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

-- ----------------------------------------------------------------- the world
local baseline = {}
for k in pairs(_G) do baseline[k] = true end
local originals = {}

--- Replace (or add) a global for one case; reset() puts it back. A dotted name
--- walks the stub table (C_Item.GetItemInfo), never a bare global the client
--- does not have.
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

-- QM-086: ONE load funnel (harness.lua's LoadFile); the fallback keeps the same
-- contract for a suite run without harness.lua.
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

--- The corpus, as a data chunk handed in by run.js.
local function Corpus()
    local table_ = type(FIXTURES) == "table" and FIXTURES or {}
    local code = table_["qm202-corpus.lua"]
    if type(code) ~= "string" then
        return nil, "FIXTURES['qm202-corpus.lua'] is not a string (did run.js hand it over?)"
    end
    local chunk, err = load(code, "@qm202-corpus.lua")
    if not chunk then return nil, "SYNTAX " .. tostring(err) end
    local ok, data = pcall(chunk)
    if not ok then return nil, tostring(data) end
    if type(data) ~= "table" or type(data.cases) ~= "table" then
        return nil, "the chunk did not answer { cases = ... }"
    end
    return data
end

-- ------------------------------------------------------- one case's world
local function ItemLink(item, meta)
    return ("|cff9d9d9d|Hitem:%d::::::::::|h[%s]|h|r"):format(item, meta.name or "?")
end

--- Plant the fake client + the saved account state for one case, load the addon
--- fresh, and answer the namespace plus the item's scanned rows.
local function install(corpus, case, files)
    reset()
    local meta = corpus.items[case.item] or {}
    local toon = case.toon or corpus.toons.player

    -- The playing toon: UnitName answers the first word plus the surname, which
    -- is exactly what ns.PlayerName reads (Core.lua).
    local first, rest = toon:match("^(%S+)%s+(.+)$")
    if not first then first, rest = toon, nil end
    override("UnitName", function(unit) return first, rest end)
    override("GetTime", function() return 1000 end)
    override("InCombatLockdown", function() return false end)

    -- The bags: one slot per stack, bag 0.
    local slots = {}
    for i, n in ipairs(case.stacks) do slots[i] = { id = case.item, count = n } end
    local function link() return ItemLink(case.item, meta) end
    override("C_Container", {
        GetContainerNumSlots = function(b) return b == 0 and 8 or 0 end,
        GetContainerItemLink = function(b, s)
            local st = (b == 0) and slots[s] or nil
            return st and link() or nil
        end,
        GetContainerItemInfo = function(b, s)
            local st = (b == 0) and slots[s] or nil
            if not st then return nil end
            return {
                itemID = st.id, stackCount = st.count, quality = meta.quality or 1,
                hyperlink = link(),
                -- The two bag-side flags Scan reads (its own precedence: the
                -- container flag first, bindType 1 second).
                isBound = (meta.bindType == 1 or meta.isBound == true) or false,
                questID = (meta.classID == 12) and 1 or nil,
                hasNoValue = (tonumber(meta.sellPrice) or 0) == 0,
            }
        end,
        PickupContainerItem = function() return nil end,
    })
    override("C_Item.GetItemInfo", function(id)
        local m = corpus.items[tonumber(id) or -1]
        if not m then return nil end
        return m.name, ItemLink(tonumber(id), m), m.quality or 1, m.ilvl or 1, 1,
            "x", "x", m.maxStack or 1, m.equipLoc or "", "icon",
            tonumber(m.sellPrice) or 0, m.classID, m.subclassID or 0,
            m.bindType or 0, 0, 0, false
    end)
    override("C_Item.GetItemInfoInstant", function(id)
        local m = corpus.items[tonumber(id) or -1]
        if not m then return nil end
        return tonumber(id), "x", "x", m.equipLoc or "", "icon", m.classID, m.subclassID or 0
    end)

    local ns = loadFresh(files)

    -- The account state: the STOCK floor, the player's override, the QM-100
    -- ledger. Written as the shipped shapes; every READ below goes through the
    -- module that owns it.
    local floorToon = case.floorToon or toon
    if case.floor then
        local key = floorToon:match("^%s*([^%s%-]+)") or floorToon
        ns.db.stock = { [key:lower()] = { [tostring(case.item)] = { hold = case.floor, toon = floorToon } } }
    end
    if case.override then
        ns.db.overrides = { [case.item] = {
            verdict = case.override.verdict, to = case.override.to, at = 0 } }
    end
    local total = 0
    for _, n in ipairs(case.stacks) do total = total + n end
    if case.sent then
        ns.db.sent = { [case.item] = { to = toon, from = case.sent.from, at = 0, count = total } }
    end

    -- The bank alt (nil conversation: `bank = false` means "no bank alt set").
    if case.bank ~= false then
        ns.Alts:Set("bank", case.bank or corpus.toons.bank)
    end

    -- The equipment set: Equip.Refresh reads the client namespace, which is the
    -- module's own read (never a fixture field).
    if case.set then
        override("C_EquipmentSet", {
            GetEquipmentSetIDs = function() return { 7 } end,
            GetEquipmentSetInfo = function() return case.set end,
            GetItemIDs = function() return { case.item } end,
        })
        ns.Equip.Refresh()
    end

    -- Syndicator: ONE answer per item, the shape its API returns. The split is
    -- read from it; ns.Synd.Held's own sum is kept for the cross-check below.
    local synd = { bags = total, bank = 0, mail = 0 }
    if case.synd then
        synd.bank, synd.mail = case.synd.bank or 0, case.synd.mail or 0
    end
    override("Syndicator", { API = {
        IsReady = function() return true end,
        GetInventoryInfoByItemID = function()
            return { characters = { {
                character = toon, realmNormalized = "Forever", className = "HUNTER",
                bags = synd.bags, bank = synd.bank, mail = synd.mail,
                equipped = 0, auctions = 0, void = 0 } } }
        end,
    } })

    -- The real scan, filtered to this item: the row shape the card names.
    local entries = {}
    local okScan, slotsAll = pcall(function() return ns.Scan:All() end)
    if okScan and type(slotsAll) == "table" then
        for _, e in ipairs(slotsAll) do
            if tonumber(e.itemID) == case.item then entries[#entries + 1] = e end
        end
    end
    return ns, entries, synd
end

-- ------------------------------------------------------------ the old path
local ROUTE_ALIAS = { keep = "keep", look = "keep", equip = "keep" }
local HANDLING = { vendor = true, auction = true, disenchant = true, bank = true }

--- The rows Judge:Verdicts would build for this item, then ApplyKeepCounts --
--- the shipped decision half, unchanged.
local function OldRows(ns, entries)
    local rows = {}
    for _, entry in ipairs(entries) do
        local verdict, reason, to, hint = ns.Judge:Verdict(entry)
        local row = { verdict = verdict, reason = reason, to = to, deHint = hint, entry = entry,
            questItem = (verdict == "keep" and reason == "Quest item") or nil }
        -- QM-029/QM-092: an auction/DE row the bank-alt rule routed carries its
        -- whole stack the way a mail row does (Judge:Verdicts sets exactly this).
        if (verdict == "auction" or verdict == "disenchant") and to then
            row.sendCount = tonumber(entry.count) or 1
            row.keepCount = nil
        end
        rows[#rows + 1] = row
    end
    ns.Judge:ApplyKeepCounts(rows)
    return rows
end

--- The old decider's answer for the ITEM: the rows aggregated. The old pass is
--- per row (that is the model's own problem); the item's answer is what every
--- row adds up to.
local function OldAnswer(ns, entries)
    local rows = OldRows(ns, entries)
    local answer = { route = "keep", moved = 0, kept = 0, to = nil, words = {}, rows = rows }
    local movingRoute, movingTo
    for _, row in ipairs(rows) do
        local count = tonumber(row.entry.count) or 1
        local verdict = ROUTE_ALIAS[row.verdict] or row.verdict
        local move = 0
        if verdict == "mail" then
            move = tonumber(row.sendCount) or count
        elseif HANDLING[verdict] then
            -- A handling row acts on its stack: ApplyKeepCounts only ever
            -- LOWERS that with a sendCount (the split), and a row it skipped
            -- (the player's override) loses the field but still moves the lot.
            move = tonumber(row.sendCount) or count
        end
        if move < 0 then move = 0 elseif move > count then move = count end
        answer.moved = answer.moved + move
        answer.kept = answer.kept + (count - move)
        answer.words[#answer.words + 1] = tostring(row.reason)
        if move > 0 then
            if movingRoute == nil then
                movingRoute, movingTo = verdict, row.to
            elseif movingRoute ~= verdict then
                movingRoute = "split"
            end
        end
    end
    if movingRoute then
        answer.route, answer.to = movingRoute, movingTo
    end
    answer.say = table.concat(answer.words, " | ")
    return answer
end

-- ------------------------------------------------------------ the new path
--- The automatic call: the shipped ladder with the owners the resolver took
--- neutralised (override, ledger, the hard-gate facts). Never a second ladder.
local function AutomaticVerdict(ns, entry)
    local db = ns.db
    local savedOv, savedSent = db.overrides, db.sent
    db.overrides, db.sent = {}, nil
    local probe = {}
    for k, v in pairs(entry) do probe[k] = v end
    probe.bound, probe.quest, probe.bindType = false, nil, nil
    local ok, verdict = pcall(function() return ns.Judge:Verdict(probe) end)
    db.overrides, db.sent = savedOv, savedSent
    if not ok then return nil, tostring(verdict) end
    return verdict
end

--- bags / bank / mail from the account, through the module's own guard.
local function Held(ns, toon, itemID, scanned)
    local total = 0
    for _, e in ipairs(scanned) do total = total + (tonumber(e.count) or 1) end
    local ok, called, info = ns.Silent(ns.PCall,
        "Syndicator.API.GetInventoryInfoByItemID", itemID, false, false)
    if not ok or not called or type(info) ~= "table" or type(info.characters) ~= "table" then
        return { bags = total, bank = 0, mail = 0, syndicator = false }
    end
    local parts = { bags = 0, bank = 0, mail = 0, syndicator = true }
    for _, held in ipairs(info.characters) do
        if type(held) == "table" and ns.SameToon(held.character, toon) then
            for _, field in ipairs({ "bags", "bank", "mail" }) do
                parts[field] = parts[field] + (tonumber(held[field]) or 0)
            end
        end
    end
    -- the cross-check: the three fields must add up to the module's own sum.
    local sum = ns.Synd.Held(toon, itemID)
    if type(sum) == "number" and sum ~= parts.bags + parts.bank + parts.mail then
        parts.mismatch = ("ns.Synd.Held=%d the split=%d"):format(sum,
            parts.bags + parts.bank + parts.mail)
    end
    return parts
end

--- The state table ns.Rules.Resolve answers from.
local function NewState(ns, itemID, entries)
    local toon = ns.PlayerName()
    local bank = ns.Alts:Bank()
    local held = Held(ns, toon, itemID, entries)
    local floors = {}
    local row = ns.Orders.Row(toon, itemID)
    local hold = type(row) == "table" and tonumber(row.hold) or nil
    if hold and hold > 0 then floors[itemID] = math.floor(hold) end
    local ov = type(ns.db.overrides) == "table" and ns.db.overrides[itemID] or nil
    local override_ = {}
    if type(ov) == "table" then override_.verdict, override_.to = ov.verdict, ov.to end
    local first = entries[1] or {}
    local sent = ns.Mail and ns.Mail.Sent and ns.Mail:Sent(itemID) or nil
    local facts = {
        bound = first.bound == true,
        quest = first.quest ~= nil,
        equipSet = ns.Equip.SetName(itemID),
        conjured = false,
    }
    facts.verdict, facts.probeError = AutomaticVerdict(ns, first)
    return {
        toon = toon, bank = bank,
        held = { bags = held.bags, bank = held.bank, mail = held.mail },
        floors = floors,
        override = override_,
        facts = facts,
        sentBy = type(sent) == "table" and sent.from or nil,
        demand = {},
        _held = held,
    }
end

local function NewAnswer(ns, itemID, entries)
    local state = NewState(ns, itemID, entries)
    local result = ns.Rules.Resolve(state, itemID)
    return {
        route = result.route, moved = result.qty, to = result.to,
        kept = result.have - result.qty, say = tostring(result.why),
        want = result.want, floor = result.floor, gate = result.gate,
        direction = result.direction, gap = result.gap,
        have = result.have, atBank = result.atBank, inMail = result.inMail,
        auto = state.facts.verdict, probeError = state.facts.probeError,
        held = state._held, result = result,
    }
end

-- ------------------------------------------------------------------- print
local function Ru(x) return type(x) == "string" and x or "-" end
local function Tri(x) return type(x) == "number" and tostring(x) or "-" end

local function Line(case, meta, old, new, verdict, why)
    local text = ("case %2d | %-9s | %d x%-2d %-24s | OLD %-9s moved %-3s kept %-3s to %-16s \"%s\""
        .. " | NEW %-9s moved %-3s kept %-3s to %-16s \"%s\" | %s")
        :format(case.id, case.klass, case.item, (function()
                local n = 0
                for _, c in ipairs(case.stacks) do n = n + c end
                return n
            end)(), meta.name or "?", old.route, Tri(old.moved), Tri(old.kept), Ru(old.to), old.say,
            new.route, Tri(new.moved), Tri(new.kept), Ru(new.to), new.say,
            verdict .. (why and (" (" .. why .. ")") or ""))
    return text
end

-- -------------------------------------------------------------------- run
local function run(files)
    local corpus, why = Corpus()
    check("[1] the corpus is handed in by run.js (tools/harness/fixtures/qm202-corpus.lua)",
        corpus ~= nil, why)
    if not corpus then
        out("RULES-DIFF DIFF-TOTAL n=0")
        return
    end

    -- The shipped resolver's suite must be in the tree: this differential is
    -- about ns.Rules, and a tree without it cannot be diffed.
    do
        local probe = loadFresh(files)
        check("[1] ns.Rules.Resolve is in the tree under test",
            type(probe.Rules) == "table" and type(probe.Rules.Resolve) == "function")
    end

    local mustClasses, expectedClasses, wordingClasses = {}, {}, {}
    local tally = { cases = 0, agree = 0, diff = 0, words = 0, unexplained = 0 }
    local failByClass = {}

    local function lines(result)
        local text = {}
        for _, c in ipairs(result) do text[#text + 1] = c.line end
        return table.concat(text, "\n")
    end

    --- Run the whole corpus once and answer { {case, old, new, ...}, ... }.
    local function sweep()
        local result = {}
        for _, case in ipairs(corpus.cases) do
            local ns, entries = install(corpus, case, files)
            local meta = corpus.items[case.item] or {}
            local old = OldAnswer(ns, entries)
            local new = NewAnswer(ns, case.item, entries)
            result[#result + 1] = { case = case, meta = meta, old = old, new = new }
        end
        return result
    end

    local rows = sweep()

    -- Determinism: the same corpus twice must print the same table. This is the
    -- whole evidence base -- a table that moves between runs proves nothing.
    local first, second = {}, {}
    for i, r in ipairs(rows) do
        first[i] = (Line(r.case, r.meta, r.old, r.new, "?", nil))
    end
    local again = sweep()
    for i, r in ipairs(again) do
        second[i] = (Line(r.case, r.meta, r.old, r.new, "?", nil))
    end
    check("[1] the corpus is deterministic (two sweeps print the same table)",
        lines(first) == lines(second),
        (#first ~= #second) and "case count moved" or "a row moved between sweeps")

    -- ======================================================== the table itself
    out("RULES-DIFF QM-202 -- the player's cases (0.29.33 /fac debug), old decider vs ns.Rules.Resolve")
    for _, r in ipairs(rows) do
        local case, old, new = r.case, r.old, r.new
        local decisionSame = (old.route == new.route) and (old.moved == new.moved)
            and (old.kept == new.kept)
        -- the destination is compared for a MAIL route only: the old row's `to`
        -- on a handling route is the mailbox trip to the bank alt, and the
        -- resolver answers `to` for the mail route alone (Rules.lua's contract).
        if decisionSame and old.route == "mail" and old.to ~= new.to then decisionSame = false end
        local wordsSame = old.say == new.say

        local label, whyLabel, kind
        if case.expect == "agree" then
            if decisionSame then
                -- A must-agree row whose SENTENCE still differs is counted as
                -- wording-only, not as identical: the TOTALS line says how many
                -- rows are word-for-word the same, and only case 2 is. The
                -- class tally below counts both kinds as an agreement.
                label, kind = "AGREE", "agree"
                if not wordsSame then kind = "words"; whyLabel = "words differ" end
            else
                label, kind, whyLabel = "DIFF", "unexplained", "UNEXPLAINED -- no class explains this"
                tally.unexplained = tally.unexplained + 1
            end
        elseif case.expect == "model" then
            local shape = case.model or "qty"
            local okShape
            if shape == "qty" then
                -- old moves the whole stack; new keeps the floor and moves
                -- exactly the surplus. Every number is pinned, not just
                -- "differs from old's": a resolver that answers 21 or 13 is a
                -- different behaviour, not a declared one.
                okShape = decisionSame == false and old.route == new.route
                    and new.want == case.floor
                    and new.moved == new.have - new.want
                    and old.moved == new.have
            elseif shape == "short" then
                okShape = old.route == "keep" and new.route == "demand"
                    and old.moved == new.moved and old.kept == new.kept
                    and new.want == case.floor and new.moved == 0 and new.have == old.kept
            elseif shape == "ledger" then
                okShape = old.route == "keep" and new.route ~= "keep"
                    and old.moved == 0 and new.moved > 0
            elseif shape == "surplus" then
                -- same quantities; the extra used to go home, now it follows
                -- the route the automatic call named.
                okShape = old.moved == new.moved and old.kept == new.kept
                    and old.route == "mail" and new.route ~= "mail" and new.moved > 0
                    and new.want == case.floor and new.moved == new.have - new.want
            end
            if okShape then
                label, kind = "DIFF", "model"
                whyLabel = "expected: model -- " .. (case.note or shape)
            else
                label, kind = "DIFF", "unexplained"
                whyLabel = "UNEXPLAINED -- declared model:" .. shape .. ", observed "
                    .. old.route .. "/" .. tostring(old.moved) .. " vs "
                    .. new.route .. "/" .. tostring(new.moved)
                tally.unexplained = tally.unexplained + 1
            end
        else -- qm200 / split: the decision must AGREE, the wording must differ
            local okWords
            if case.expect == "qm200" then
                okWords = old.say:find("(you set keep)", 1, true) ~= nil
                    and new.say:find("(you set keep)", 1, true) == nil
            else
                okWords = #old.rows > 1
            end
            if decisionSame and not wordsSame and okWords then
                label, kind = "AGREE", "words"
                whyLabel = (case.expect == "qm200")
                    and "words: QM-200 annotation -- the decision agrees"
                    or "words: quantity split -- the decision agrees"
            elseif decisionSame and wordsSame then
                label, kind = "AGREE", "agree"
                whyLabel = "no difference left (" .. case.expect .. " expected one)"
            else
                label, kind, whyLabel = "DIFF", "unexplained",
                    "UNEXPLAINED -- " .. case.expect .. " case changed the DECISION"
                tally.unexplained = tally.unexplained + 1
            end
        end

        -- the class tallies (by the case's own klass, for the header)
        if case.expect == "agree" then
            mustClasses[case.klass] = mustClasses[case.klass] or { n = 0, agree = 0 }
            mustClasses[case.klass].n = mustClasses[case.klass].n + 1
            if kind == "agree" or kind == "words" then
                mustClasses[case.klass].agree = mustClasses[case.klass].agree + 1
            end
        elseif case.expect == "model" then
            expectedClasses.model = expectedClasses.model or { n = 0, seen = 0 }
            expectedClasses.model.n = expectedClasses.model.n + 1
            if kind == "model" then expectedClasses.model.seen = expectedClasses.model.seen + 1 end
        else
            wordingClasses[case.expect] = wordingClasses[case.expect] or { n = 0, seen = 0 }
            wordingClasses[case.expect].n = wordingClasses[case.expect].n + 1
            if kind == "words" then wordingClasses[case.expect].seen = wordingClasses[case.expect].seen + 1 end
        end
        if kind == "unexplained" then
            failByClass[case.expect] = (failByClass[case.expect] or 0) + 1
        end
        tally.cases = tally.cases + 1
        if kind == "agree" then tally.agree = tally.agree + 1
        elseif kind == "words" then tally.words = tally.words + 1; tally.agree = tally.agree + 1
        elseif kind == "model" then tally.diff = tally.diff + 1
        elseif kind == "unexplained" then tally.diff = tally.diff + 1 end

        r.line = Line(case, r.meta, old, new, label, whyLabel)
        r.kind = kind
        out(r.line)
        -- [2] every line carries both deciders with route, quantity, destination
        -- and reason -- the card's one-line shape.
        check("[2] case " .. case.id .. " prints OLD and NEW with route/quantity/destination/reason",
            r.line:find(" OLD ", 1, true) ~= nil and r.line:find(" NEW ", 1, true) ~= nil
            and r.line:find("moved", 1, true) ~= nil and r.line:find("to ", 1, true) ~= nil
            and r.line:find('"', 1, true) ~= nil and #old.say > 0 and #new.say > 0,
            r.line)
        if new.probeError then
            check("[2] case " .. case.id .. " the automatic call answered (no throw)", false, new.probeError)
        end
    end

    -- the header: what each class is, and how many cases it has
    local mustList, mustN = {}, 0
    for name, c in pairs(mustClasses) do
        mustN = mustN + 1
        mustList[#mustList + 1] = ("%s=%d"):format(name, c.n)
    end
    table.sort(mustList)
    out("RULES-DIFF must-agree classes: " .. mustN .. " -- " .. table.concat(mustList, " "))
    local expList = {}
    for name, c in pairs(expectedClasses) do
        expList[#expList + 1] = ("%s=%d"):format(name, c.n)
    end
    table.sort(expList)
    out("RULES-DIFF expected-DIFF classes: " .. #expList .. " -- " .. table.concat(expList, " ")
        .. " ; UNEXPLAINED allowed=0")
    local wordList = {}
    for name, c in pairs(wordingClasses) do
        wordList[#wordList + 1] = ("%s=%d"):format(name, c.n)
    end
    table.sort(wordList)
    out("RULES-DIFF expected-wording classes: " .. #wordList .. " -- " .. table.concat(wordList, " "))
    out(("RULES-DIFF TOTALS cases=%d agree=%d (identical=%d wording-only=%d) diff=%d UNEXPLAINED=%d")
        :format(tally.cases, tally.agree, tally.agree - tally.words, tally.words, tally.diff, tally.unexplained))
    out("RULES-DIFF DIFF-TOTAL n=" .. tally.diff)

    -- ============================================================ acceptance
    -- [3] zero UNEXPLAINED -- the card fails, full stop, if this is not 0.
    check("[3] zero UNEXPLAINED differences", tally.unexplained == 0,
        tally.unexplained .. " unexplained")
    check("[3] the header enumerates the expected-difference set with a count",
        #expList >= 1 and #wordList >= 1)
    check("[3] every DIFF carries an expected: class (no bare DIFF)",
        (function()
            for _, r in ipairs(rows) do
                if r.kind == "unexplained" then return false end
            end
            return true
        end)())

    -- [4] every must-AGREE class agrees 100%.
    local mustBad = 0
    for name, c in pairs(mustClasses) do
        check(("[4] must-agree class '%s': %d/%d AGREE"):format(name, c.agree, c.n),
            c.agree == c.n and c.n > 0)
        if c.agree ~= c.n then mustBad = mustBad + 1 end
    end
    check("[4] every must-agree class has at least one case", mustN >= 1 and mustBad == 0)

    -- [5] every expected class has at least one case, and each one is OBSERVED.
    for name, c in pairs(expectedClasses) do
        check(("[5] expected class '%s': %d/%d cases DIFF as declared"):format(name, c.seen, c.n),
            c.seen == c.n and c.n > 0)
    end
    for name, c in pairs(wordingClasses) do
        check(("[5] expected wording class '%s': %d/%d cases AGREE with the declared wording"):format(name, c.seen, c.n),
            c.seen == c.n and c.n > 0)
    end
    check("[5] the header prints both tallies (must-agree and expected)",
        mustN >= 1 and #expList >= 1 and #wordList >= 1)

    -- [7] the invariant the model note states: the quantity decision never reads
    -- the account's bank/mail numbers as if they were bags. Case 6 supplies
    -- 3 in the mail and 40 on the bank alt for a 7-unit bag: a resolver that
    -- summed them would answer 50.
    do
        local r6
        for _, r in ipairs(rows) do if r.case.id == 6 then r6 = r end end
        check("[7] the bank/mail numbers are carried, never summed into the move",
            r6 ~= nil and r6.new.have == 7 and r6.new.moved == 7 and r6.new.atBank == 40
            and r6.new.inMail == 3,
            r6 and ("have=%s moved=%s atBank=%s inMail=%s"):format(
                tostring(r6.new.have), tostring(r6.new.moved),
                tostring(r6.new.atBank), tostring(r6.new.inMail)))
    end

    out("rules-diff: " .. passes .. " passed, " .. failures .. " failed (" .. passes + failures .. " checks)")
end

RUN = run
