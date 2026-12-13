-- postingplan.lua -- QM-242 evidence: the POSTING PLAN.
--
-- Posting already answered "what may I post"; a LIST of that tells the player
-- nothing about the ONE resource he spends -- bag slots. The plan is the same
-- surplus, RANKED BY THE GOLD ONE BAG SLOT OF IT IS WORTH, every row carrying
-- the rule that decided it, and the header carrying the total the plan is worth.
--
-- The plan owns no rule of its own, and this suite pins that too: the
-- post/vendor call is Prices:Compare's (QM-208's floor / 2x ratio / high-value
-- bar), the refusal sentence is Judge.RefusalText's own words, the grouping is
-- the AH window's (UI/Auction.lua's Panel.Collect: one group per item id,
-- first-seen bag order). A plan row and a panel row are the same row.
--
-- Blocks:
--   [1] the four kinds of surplus (two posts, one vendor-because-under-vendor,
--       one with no price) -> the WHOLE plan string: header, order, every
--       reason, and an `est.` that sums the post rows only
--   [2] the no-price row: prints `no price`, sits LAST, and removing it moves
--       the estimate by exactly zero (both plans' est pinned)
--   [3] the vendor row's sentence names BOTH numbers -- the market net and the
--       vendor price it lost to (QM-208's under_vendor sentence)
--   [4] the sort key is gold per BAG SLOT, not the total: a fixture whose
--       totals invert the slot order ranks the smaller total first
--   [5] zero surplus -> ONE line that says so, never an empty table
--   [6] grouping and candidacy: two stacks of one item are ONE row with two
--       slots and summed units; bound / quest / keep rows are not in the plan;
--       a post the price gate refused says what the gate said (the row's own
--       sentence, not a plan-invented one)
--   [7] `/fac plan` prints exactly the plan's lines and posts nothing (the
--       auction house's posting calls are counted and stay at 0)
--
-- Run AFTER harness.lua (it replaces RUN):
--   node run.js <addonDir> harness.lua postingplan.lua

unpack = unpack or table.unpack

local out = print
local failures, passes = 0, 0
local function check(name, cond, detail)
    if cond then
        passes = passes + 1
        out("PASS  " .. name)
    else
        failures = failures + 1
        out("FAIL  " .. name .. (detail ~= nil and ("  :: " .. tostring(detail)) or ""))
    end
end

local function join(lines)
    return table.concat(lines, "\n")
end

-- ----------------------------------------------------------------- the world
-- Same shape as posting.lua's harness: a bare `ns` loaded from the shipped
-- files, one stub where the client would speak, and the fixture's own prices.
local baseline = {}
for k in pairs(_G) do baseline[k] = true end
local originals = {}
local function override(name, value)
    if originals[name] == nil then
        originals[name] = { had = rawget(_G, name) ~= nil, value = rawget(_G, name) }
    end
    _G[name] = value
end
local function reset()
    for name, o in pairs(originals) do _G[name] = o.had and o.value or nil end
    originals = {}
    for k in pairs(_G) do if not baseline[k] then _G[k] = nil end end
    _G.SlashCmdList = {}
    _G.UISpecialFrames = {}
    _G.FacteurDB = nil
end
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

-- The auction house's posting calls, counted. A plan that posted would make
-- this number non-zero; nothing else in this suite can.
local POSTED = 0
local function installAH()
    override("C_AuctionHouse", {
        PostItem = function() POSTED = POSTED + 1 end,
        PostCommodity = function() POSTED = POSTED + 1 end,
        ConfirmPostItem = function() POSTED = POSTED + 1 end,
        ConfirmPostCommodity = function() POSTED = POSTED + 1 end,
    })
end

-- A bag stack as Scan:Entry builds one: the units in the stack, the vendor value
-- PER UNIT (Prices:Compare multiplies it by the count itself).
local function stack(itemID, count, sellPrice, classID, name)
    return { itemID = itemID, count = count, sellPrice = sellPrice,
        classID = classID, subclassID = 0, name = name }
end

--- A judged row as Judge:Verdicts returns one. `reason` is Judge's own sentence
--- for that verdict -- the plan may QUOTE it, never paraphrase it.
local function jrow(verdict, entry, reason)
    return { verdict = verdict, entry = entry, reason = reason }
end

local function world(files, opts)
    opts = opts or {}
    reset()
    POSTED = 0
    installAH()
    override("print", function() end)
    override("InCombatLockdown", function() return false end)
    override("UnitName", function() return "Amelia" end)
    _G.FacteurDB = {}
    -- Prices: Auctorator's public v1 API is the price source under test; Midas
    -- is absent, so the chain falls straight to it. An id that is NOT seeded has
    -- no price at all -- exactly the "no price" fixture.
    _G.Auctionator = InstallAuctionator({ prices = opts.prices or {} })
    local ns = loadFresh(files)
    return ns
end

-- ---------------------------------------------------------------- the fixtures
-- Copper per unit, gross buyout. The AH keeps 5%, so net = floor(unit*units*0.95).
--
--   Mageweave Bandage  1 stack  20 units  53c ea  -> net  1007  (10s 7c)  1007/slot
--   Copper Ore         3 stacks 60 units  21c ea  -> net  1197  (11s 97c)  399/slot
--   Heavy Silk Bandage 3 stacks 60 units   5s ea  -> net 28500 (2g 85s), vendor
--                                                     4g 20s -> the high-value
--                                                     stack that LOSES to the vendor
--   Scrap Widget       1 stack  20 units  no price -> last, never counted
local PRICES = { ["10011"] = 53, ["10012"] = 21, ["10013"] = 500 }

local function fourKinds()
    local rows = {}
    rows[#rows + 1] = jrow("auction",
        stack(10011, 20, 20, 7, "Mageweave Bandage"), "AH 10s 7c (53c ea)")
    for _ = 1, 3 do
        rows[#rows + 1] = jrow("auction",
            stack(10012, 20, 5, 7, "Copper Ore"), "AH 3s 99c (21c ea)")
    end
    for _ = 1, 3 do
        rows[#rows + 1] = jrow("vendor",
            stack(10013, 20, 700, 15, "Heavy Silk Bandage"), "Vendor 1g 40s")
    end
    rows[#rows + 1] = jrow("vendor",
        stack(10014, 20, 300, 15, "Scrap Widget"), "Vendor 60s")
    return rows
end

-- =========================================================================== RUN
local function run(files)
    -- ------------------------------------------- [1] the four kinds, whole string
    do
        -- The whole plan, pinned as ONE string: a reordering, a reworded reason,
        -- a different estimate and a lost column all fail here.
        local EXPECT = table.concat({
            "POSTING PLAN · 8 slots · ranked by gold per bag slot · post first,"
                .. " no price last · est. 22s 4c (post rows only)",
            "  Mageweave Bandage    1 stack    53c ea   est.  10s 7c   post",
            "  Copper Ore          3 stacks    21c ea   est. 11s 97c   post",
            "  Heavy Silk Bandage  3 stacks  5s 0c ea   est.       -   vendor"
                .. " (AH nets 2g 85s - under vendor 4g 20s)",
            "  Scrap Widget         1 stack  no price   est.       -   no price",
        }, "\n")
        local ns = world(files, { prices = PRICES })
        local plan = ns.Posting.Plan(fourKinds())
        check("[1] the four kinds print the whole plan, header and rows, in order",
            join(plan.lines) == EXPECT, join(plan.lines))
        check("[1] ...two rows are posts, the estimate is the POST rows only",
            plan.post == 2 and plan.est == 2204, ("post=%s est=%s"):format(
                tostring(plan.post), tostring(plan.est)))
        check("[1] ...the header says the SORT KEY and that est. is post-only",
            plan.lines[1]:find("ranked by gold per bag slot", 1, true) ~= nil
                and plan.lines[1]:find("(post rows only)", 1, true) ~= nil,
            plan.lines[1])
        check("[1] ...the vendor row's own value (4g 20s) is NOT in the estimate",
            plan.est == 1007 + 1197, tostring(plan.est))
    end

    -- ------------------------------------------------- [2] the row with no price
    do
        local ns = world(files, { prices = PRICES })
        local withNone = ns.Posting.Plan(fourKinds())
        local without = {}
        for _, r in ipairs(fourKinds()) do
            if r.entry.itemID ~= 10014 then without[#without + 1] = r end
        end
        local withoutNone = ns.Posting.Plan(without)
        local last = withNone.rows[#withNone.rows]
        check("[2] the unpriced stack is the LAST row and says `no price`",
            last and last.itemID == 10014 and last.reason == "no price"
                and last.est == "-", last and last.reason or "no row")
        check("[2] ...its line carries `no price`, never a bare 0c",
            withNone.lines[#withNone.lines]:find("no price", 1, true) ~= nil
                and withNone.lines[#withNone.lines]:find("0c", 1, true) == nil,
            withNone.lines[#withNone.lines])
        check("[2] ...removing it does not move the estimate (or the slots it was)",
            withNone.est == withoutNone.est and withNone.est == 2204, (
                "with=%s without=%s"):format(tostring(withNone.est), tostring(withoutNone.est)))
        check("[2] ...a plan of ONLY unpriced rows estimates 0 copper, not a guess",
            (function()
                local p = ns.Posting.Plan({ jrow("vendor",
                    stack(10014, 20, 300, 15, "Scrap Widget"), "Vendor 60s") })
                return p.est == 0 and p.post == 0 and p.count == 1
                    and p.lines[2]:find("no price", 1, true) ~= nil
            end)(), "only-unpriced")
    end

    -- -------------------------------------- [3] the vendor sentence, both numbers
    do
        local ns = world(files, { prices = PRICES })
        local plan = ns.Posting.Plan(fourKinds())
        local vendorRow
        for _, r in ipairs(plan.rows) do
            if r.itemID == 10013 then vendorRow = r end
        end
        check("[3] the vendor row names the market net AND the vendor price",
            vendorRow and vendorRow.reason:find("AH nets 2g 85s", 1, true) ~= nil
                and vendorRow.reason:find("under vendor 4g 20s", 1, true) ~= nil,
            vendorRow and vendorRow.reason or "no row")
        check("[3] ...and it is the gate's own sentence, not a plan-invented one",
            vendorRow and vendorRow.reason ==
                "vendor (" .. ns.Judge.RefusalText("under_vendor", 28500, 42000) .. ")",
            vendorRow and vendorRow.reason or "no row")
        check("[3] ...the vendor row is a vendor row, never a post",
            vendorRow and vendorRow.verb == "vendor", vendorRow and vendorRow.verb or "no row")
    end

    -- ------------------------------------------------------- [4] the sort key
    do
        -- Copper Ore: 1197 total over 3 slots. Mageweave Bandage: 1007 total in
        -- 1 slot. Totals say Copper first; gold per SLOT says Mageweave first,
        -- and a slot is the resource the player is short of.
        local ns = world(files, { prices = PRICES })
        local plan = ns.Posting.Plan({
            jrow("auction", stack(10012, 20, 5, 7, "Copper Ore"), "AH 3s 99c (21c ea)"),
            jrow("auction", stack(10012, 20, 5, 7, "Copper Ore"), "AH 3s 99c (21c ea)"),
            jrow("auction", stack(10012, 20, 5, 7, "Copper Ore"), "AH 3s 99c (21c ea)"),
            jrow("auction", stack(10011, 20, 20, 7, "Mageweave Bandage"), "AH 10s 7c (53c ea)"),
        })
        check("[4] the smaller TOTAL with the better gold/slot ranks FIRST",
            plan.rows[1].itemID == 10011 and plan.rows[2].itemID == 10012, (
                "%s then %s"):format(tostring(plan.rows[1].itemID), tostring(plan.rows[2].itemID)))
        check("[4] ...because 1007c in one slot beats 1197c across three (1007 vs 399)",
            plan.rows[1].net == 1007 and plan.rows[1].stacks == 1
                and plan.rows[2].net == 1197 and plan.rows[2].stacks == 3, (
                "first net=%s stacks=%s | second net=%s stacks=%s"):format(
                    tostring(plan.rows[1].net), tostring(plan.rows[1].stacks),
                    tostring(plan.rows[2].net), tostring(plan.rows[2].stacks)))
        check("[4] ...the estimate still sums the whole plan (1007 + 1197)",
            plan.est == 2204, tostring(plan.est))
        check("[4] ...and the order is the plan's, not the bag's",
            plan.lines[2]:find("Mageweave Bandage", 1, true) ~= nil
                and plan.lines[3]:find("Copper Ore", 1, true) ~= nil, join(plan.lines))
    end

    -- ------------------------------------------------------ [5] nothing to post
    do
        local ns = world(files, { prices = PRICES })
        local plan = ns.Posting.Plan({})
        check("[5] zero surplus prints ONE line, not an empty table",
            #plan.lines == 1 and plan.empty == true and plan.count == 0,
            ("lines=%d empty=%s"):format(#plan.lines, tostring(plan.empty)))
        check("[5] ...and that line says there is nothing to post",
            plan.lines[1] == "POSTING PLAN · nothing to post", plan.lines[1])
        local keepOnly = ns.Posting.Plan({
            jrow("keep", stack(10011, 20, 20, 7, "Mageweave Bandage"), "Quest item"),
            jrow("mail", stack(10012, 20, 5, 7, "Copper Ore"), "bank alt"),
        })
        check("[5] ...a bags of keep/mail rows is still `nothing to post`",
            keepOnly.empty == true and #keepOnly.lines == 1, join(keepOnly.lines))
    end

    -- ------------------------------------------- [6] grouping and candidacy
    do
        local ns = world(files, { prices = { ["10015"] = 30, ["10016"] = 30 } })
        local twoStacks = ns.Posting.Plan({
            jrow("auction", stack(10015, 20, 2, 7, "Linen Cloth"), "AH"),
            jrow("auction", stack(10015, 20, 2, 7, "Linen Cloth"), "AH"),
        })
        check("[6] two stacks of one item are ONE row with two slots",
            twoStacks.count == 1 and twoStacks.rows[1].stacks == 2
                and twoStacks.rows[1].units == 40, (
                "count=%s stacks=%s units=%s"):format(tostring(twoStacks.count),
                    tostring(twoStacks.rows[1] and twoStacks.rows[1].stacks),
                    tostring(twoStacks.rows[1] and twoStacks.rows[1].units)))
        check("[6] ...and the group is priced as the group (40 units, not 20)",
            twoStacks.rows[1].net == 1140 and twoStacks.est == 1140, (
                "net=%s est=%s"):format(tostring(twoStacks.rows[1].net),
                    tostring(twoStacks.est)))
        local filtered = ns.Posting.Plan({
            jrow("vendor", (function()
                local e = stack(10015, 20, 2, 15, "Soulbound Blade")
                e.bound = true
                return e
            end)(), "Vendor 40c"),
            { verdict = "keep", reason = "Quest item", questItem = true,
                entry = stack(10015, 20, 2, 15, "Quest Thing") },
            jrow("keep", stack(10015, 20, 2, 15, "Kept Thing"), "iLvl 34 vs 27 worn"),
        })
        check("[6] bound, quest and keep rows are never plan rows",
            filtered.empty == true and filtered.count == 0, join(filtered.lines))
        -- A reagent the price gate refused is still POSTED (QM-079), and the
        -- plan says so in the row's own words instead of hiding the gate.
        local gateRow = jrow("auction", stack(10016, 20, 1, 7, "Peacebloom"),
            ns.Judge.RefusalText("under_floor", 570, 20) .. "; reagent, posting anyway")
        local gated = ns.Posting.Plan({ gateRow })
        check("[6] a post the gate warned about carries the row's own sentence",
            gated.rows[1].verb == "post"
                and gated.rows[1].reason == "post (" .. gateRow.reason .. ")", (
                tostring(gated.rows[1].verb) .. " / " .. tostring(gated.rows[1].reason)))
        check("[6] ...and it still counts in the estimate (it is a post)",
            gated.est == 570 and gated.post == 1, tostring(gated.est))
    end

    -- ----------------------------------------------- [7] /fac plan, read-only
    do
        local ns = world(files, { prices = PRICES })
        local printed = {}
        override("print", function(text) printed[#printed + 1] = tostring(text) end)
        ns.Judge.Verdicts = function() return fourKinds() end
        local plan = ns.Posting.Plan(fourKinds())
        _G.SlashCmdList.FACTEUR("plan")
        local PREFIX = "|cff4f8bbdFacteur|r "
        local stripped = {}
        for i = 1, #printed do
            local line = printed[i]
            if line:sub(1, #PREFIX) == PREFIX then line = line:sub(#PREFIX + 1) end
            stripped[#stripped + 1] = line
        end
        check("[7] /fac plan prints the plan's own lines, once each",
            join(stripped) == join(plan.lines), ("printed %d: %s"):format(
                #stripped, join(stripped)))
        check("[7] ...and the auction house's posting calls stay at 0", POSTED == 0,
            tostring(POSTED))
    end

    out(("\n%d passed, %d failure(s)"):format(passes, failures))
    if failures > 0 then error("postingplan failures: " .. failures) end
end

_G.RUN = run
