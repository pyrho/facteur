-- qm240.lua -- QM-240: `/fac why <item>` -- one sentence, in the player's
-- language, naming the gate that decided the item and quoting the numbers that
-- gate used. The reasons already exist in the /fac debug dump; this command is
-- the "why did it do that?" answer, and it must never rephrase a gate.
--
-- Blocks:
--   [1] the vendor case, EXACTLY: an item whose AH nets 26s 4c against a
--       52s 72c 2x bar prints `vendor · AH nets 26s 4c - under 2x vendor
--       (52s 72c)` -- the string RefusalText itself prints (one vocabulary,
--       one spelling), and the row's own parenthetical is the same sentence.
--       Card pin 1 spelled this `26s 04c, under`; Money never zero-pads
--       copper ("%ds %dc") and the gate's joiner is " - ", so the pin is read
--       as "the gate's own sentence, verbatim" -- which is what it asserts.
--   [2] the floor case: on the bank alt, Brinwen's floor 20 / held 5 / the bank
--       alt's 120 -- the CapWord sentence plus the sender's count
--   [3] an order's cap and quote ride along: over cap says so, under cap says
--       so, no cap -> the clause is ABSENT. "Absent" is pinned as the WHOLE
--       line (`auction · ` + the row's own reason, and that exact fixture
--       string), not as a ban on two cap-vocabulary substrings: a clause in
--       other words must fail just as loudly as the addon's own wording.
--   [4] unknown / ambiguous name -> the index's own sentence, verbatim (the
--       why line IS the index's string, not a re-worded copy)
--   [5] no price known -> `no price`, never `0c`; no reading -> `no reading yet`
--   [6] /fac why with no argument -> one usage line naming a link and a name
--   [7] it never writes: ns.db.overrides is the same table with the same size
--       before and after every call above
--
-- Run after harness.lua (it replaces RUN):
--   cd tools/harness && node run.js <addonDir> harness.lua qm240.lua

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

-- ----------------------------------------------------------------- the world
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

local NOW = 1795821523

-- The items. `sell` and `unit` are copper per PIECE; count/cut/floor/2x are the
-- addon's own maths. BANDAGE's numbers are pin 1's: net floor(2742*0.95) = 2604
-- = 26s 04c, vendor 2636 = 26s 36c, and 2x that is 52s 72c.
local BANDAGE = 4197
local WATER   = 4200
local TENT_OVER, TENT_OK, TENT_NOCAP, TENT_NOPRICE = 4201, 4202, 4203, 4204
local SILK_A, SILK_B = 4306, 4307

local ITEMS = {
    [BANDAGE]     = { name = "Mageweave Bandage",  classID = 0, sell = 2636, count = 1, unit = 2742 },
    [WATER]       = { name = "Enchanted Water",    classID = 0, sell = 0,    count = 120 },
    [TENT_OVER]   = { name = "Camp Tent",          classID = 0, sell = 0,    count = 1, unit = 2000 },
    [TENT_OK]     = { name = "Traveler's Tent",    classID = 0, sell = 0,    count = 1, unit = 1100 },
    [TENT_NOCAP]  = { name = "Ritual Tent",        classID = 0, sell = 0,    count = 1, unit = 1300 },
    [TENT_NOPRICE]= { name = "Festival Tent",      classID = 0, sell = 0,    count = 1 },
    [SILK_A]      = { name = "Silk Cloth",         classID = 7, sell = 150,  count = 1 },
    [SILK_B]      = { name = "Silk Cloth",         classID = 7, sell = 150,  count = 1 },
}

local function link(id)
    return ("|cff9d9d9d|Hitem:%d::::::::::|h[%s]|h|r"):format(id, ITEMS[id].name)
end

-- opts: me, bags, prices, held (Syndicator bags per toon), ordersOn
local chat
local function world(files, opts)
    opts = opts or {}
    reset()
    chat = {}
    local me = opts.me or "Brinwen"
    local bags = opts.bags or {}
    override("C_ChatInfo", { Print = function(t) chat[#chat + 1] = tostring(t) end })
    override("C_Container", {
        GetContainerNumSlots = function(b) return b == 0 and #bags or 0 end,
        GetContainerNumFreeSlots = function() return 0, 0 end,
        GetContainerItemLink = function(b, s)
            return b == 0 and bags[s] and link(bags[s]) or nil
        end,
        GetContainerItemInfo = function(b, s)
            local id = b == 0 and bags[s]
            if not id then return nil end
            local it = ITEMS[id]
            return { itemID = id, stackCount = it.count, quality = 1,
                isBound = false, isLocked = false, hasNoValue = false, hyperlink = link(id) }
        end,
        PickupContainerItem = function() return nil end,
    })
    local prices = {}
    for id, it in pairs(ITEMS) do
        if it.unit then prices[tostring(id)] = it.unit end
    end
    for id, unit in pairs(opts.prices or {}) do prices[tostring(id)] = unit end
    override("Auctionator", InstallAuctionator({ prices = prices }))
    local held = opts.held or {}
    local allIds = {}
    for _, id in ipairs(bags) do allIds[#allIds + 1] = id end
    override("Syndicator", { API = {
        GetAllCharacters = function()
            local list = {}
            for _, n in ipairs({ "Brinwen", "Coppegate", "Amelia" }) do list[#list + 1] = n .. "-Forever" end
            return list
        end,
        -- QM-240: the ItemIndex's bag pool is Syndicator's own snapshot
        -- (HeldIDs -> GetByCharacterFullName), so the fixture answers it too --
        -- otherwise /fac why cannot resolve a NAME at all.
        GetByCharacterFullName = function()
            local rows = {}
            for _, id in ipairs(allIds) do
                rows[#rows + 1] = { itemID = id, itemCount = ITEMS[id].count or 1 }
            end
            return { bags = { [0] = rows } }
        end,
        GetInventoryInfoByItemID = function(itemID)
            local rows = {}
            for _, n in ipairs({ "Brinwen", "Coppergate", "Amelia" }) do
                local count = held[n] and held[n][tonumber(itemID)]
                if count then
                    rows[#rows + 1] = { character = n, bags = count, bank = 0, mail = 0 }
                end
            end
            return { characters = rows }
        end,
    } })
    override("GetTime", function() return NOW end)
    override("time", function() return NOW end)
    override("InCombatLockdown", function() return false end)
    override("GetCurrentKeyBoardFocus", function() return nil end)
    override("IsShiftKeyDown", function() return false end)
    override("UnitName", function() return me, nil end)
    override("UnitClass", function() return "Paladin", "PALADIN" end)
    override("UnitFactionGroup", function() return "Alliance", "Alliance" end)
    override("GetZoneText", function() return "Hillsbrad Foothills" end)
    override("GetRealmName", function() return "Forever-Test" end)
    override("C_GameRules", { GetCurrentGameModeRecordID = function() return 1 end })
    override("C_Timer", { After = function(delay, fn) if fn then fn() end end })
    override("GetInventorySlotInfo", function(name) return 5, name end)
    override("GetInventoryItemLink", function() return nil end)
    override("C_Item.GetItemInfo", function(id)
        local it = ITEMS[id]
        if not it then return nil end
        return it.name, link(id), 1, 1, 1, "x", "x", 20, "", "icon", it.sell,
            it.classID, 0, 0
    end)
    override("C_Item.GetItemInfoInstant", function(id)
        local it = ITEMS[id]
        if not it then return nil end
        return id, "x", "x", "", "icon", it.classID, 0
    end)

    local addon = loadFresh(files)
    if opts.bank then addon.Alts:Set("bank", opts.bank) end
    if opts.ordersOn then
        addon.db.flags = addon.db.flags or {}
        addon.db.flags.orders = true
    end
    for _, o in ipairs(opts.orders or {}) do
        addon.Orders.Add(o.toon, o.id, o.qty or 20, o.cap, nil)
    end
    for _, h in ipairs(opts.holds or {}) do
        addon.Orders.SetHold(h.toon, h.id, h.count)
    end
    return addon
end

--- What the player sees: drive the SLASH HANDLER (the player's own path), not
--- Logic/Why directly -- a dot-declared function called with a colon is the
--- classic silent hole.
local function why(ns, arg)
    chat = {}
    local cmd = _G.SlashCmdList and _G.SlashCmdList.FACTEUR
    if type(cmd) ~= "function" then return nil end
    local ok, err = pcall(cmd, "why " .. arg)
    if not ok then return "SLASH ERROR: " .. tostring(err) end
    local line = chat[#chat]
    if type(line) == "string" then
        -- ns.Print prefixes "|cff4f8bbdFacteur|r "
        return (line:gsub("^|c%x%x%x%x%x%x%x%xFacteur|r ", ""))
    end
    return nil
end

local function overrideCount(ns)
    local n = 0
    for _ in pairs(type(ns.db.overrides) == "table" and ns.db.overrides or {}) do n = n + 1 end
    return n
end

local function run(files)
    -- ================================================================== 1
    -- The vendor case: pin 1, verbatim. `thin_margin` is the gate; the sentence
    -- is RefusalText's own, so the why line and the row's parenthetical are one
    -- spelling of one answer.
    do
        local ns = world(files, { me = "Brinwen", bags = { BANDAGE }, bank = "Coppegate" })
        ns.Judge:Verdicts()
        local before = overrideCount(ns)
        local line = why(ns, "Mageweave Bandage")
        check("[1] the vendor clause, exactly RefusalText's own sentence",
            line == "vendor \194\183 AH nets 26s 4c - under 2x vendor (52s 72c)",
            tostring(line))
        -- the same answer the ROW carries: the why line's clause is the row's
        -- own parenthetical, so a mutation of the why reader shows up here too
        local row = ns.Judge.last.rows[1]
        check("[1] ...and the row's parenthetical is that same sentence",
            type(row) == "table" and row.verdict == "vendor"
                and row.reason == "Vendor 26s 36c (AH nets 26s 4c - under 2x vendor (52s 72c))",
            type(row) == "table" and tostring(row.reason) or "no row")
        check("[1] a numeric id and an item link name the same item",
            why(ns, tostring(BANDAGE)) == line
                and why(ns, "|cff9d9d9d|Hitem:4197::::::::::|h[Mageweave Bandage]|h|r") == line,
            tostring(why(ns, tostring(BANDAGE))))
        check("[1] it never wrote an override", overrideCount(ns) == before,
            (before .. " -> " .. overrideCount(ns)))
    end

    -- ================================================================== 2
    -- The floor case: the bank alt holds 120 of Brinwen's floor-20 item and she
    -- holds 5, so the demand pass mails 15. The sentence is CapWord's own, plus
    -- the sender's count -- floor, her count, the bank alt's count.
    do
        local ns = world(files, {
            me = "Coppergate", bank = "Coppergate",
            bags = { WATER },
            held = { Brinwen = { [WATER] = 5 }, Coppergate = { [WATER] = 120 } },
            holds = { { toon = "Brinwen", id = WATER, count = 20 } },
        })
        ns.Judge:Verdicts()
        local line = why(ns, "Enchanted Water")
        check("[2] the mail sentence names the destination, the floor and BOTH counts",
            type(line) == "string" and has(line, "mail to Brinwen")
                and has(line, "floor 20") and has(line, "has 5")
                and has(line, "the bank alt holds 120"),
            tostring(line))
        -- the clause is the row's own CapWord sentence, not a re-worded copy
        local sentence
        for _, r in ipairs(ns.Judge.last.rows) do
            if type(r.parts) == "table" and type(r.reason) == "string" then sentence = r.reason end
        end
        check("[2] ...and it starts with that row's own `Brinwen has 5, floor 20 - send 15`",
            type(line) == "string" and type(sentence) == "string"
                and has(line, sentence),
            tostring(sentence))
    end

    -- ================================================================== 3
    -- An order for the item: the cap and the quote ride along. Over cap says so,
    -- under cap says so, and with no cap the clause is ABSENT.
    do
        local ns = world(files, {
            me = "Brinwen", bank = "Coppegate", bags = { TENT_OVER, TENT_OK, TENT_NOCAP, TENT_NOPRICE },
            ordersOn = true,
            orders = {
                { toon = "Brinwen", id = TENT_OVER, qty = 5, cap = 1200 },
                { toon = "Brinwen", id = TENT_OK, qty = 5, cap = 1200 },
                { toon = "Brinwen", id = TENT_NOCAP, qty = 5 },
                { toon = "Brinwen", id = TENT_NOPRICE, qty = 5, cap = 1200 },
            },
        })
        ns.Judge:Verdicts()
        local over = why(ns, "Camp Tent")
        check("[3] over cap: the line says so, with the order's own `> Ns cap`",
            type(over) == "string" and has(over, "your own call, over cap: 20s ea > 12s cap"),
            tostring(over))
        local under = why(ns, "Traveler's Tent")
        check("[3] under cap: the line names the cap and the market",
            type(under) == "string" and has(under, "your own call, cap 12s: 11s ea"),
            tostring(under))
        local none = why(ns, "Ritual Tent")
        -- Pin 3 is about the WHOLE line, not the addon's cap vocabulary: with no
        -- cap the answer is the row's verdict and the row's own reason and
        -- NOTHING else. Banning two substrings ("your own call", "cap 12s") only
        -- certifies those two spellings -- a clause worded any other way sailed
        -- through at 21/0 (reviewer M7: `no cap set`). So the line is pinned
        -- whole: `auction · ` + the row's own reason, and that exact string for
        -- this fixture. Any appended clause, whoever words it and wherever it is
        -- born, breaks the equality and lands on this named FAIL.
        local noCapRow
        for _, cand in ipairs(ns.Judge.last.rows) do
            if type(cand) == "table" and type(cand.entry) == "table"
                and tonumber(cand.entry.itemID) == TENT_NOCAP then noCapRow = cand end
        end
        check("[3] no cap: the clause is absent",
            type(none) == "string" and type(noCapRow) == "table"
                and type(noCapRow.reason) == "string"
                and none == ("auction \194\183 " .. noCapRow.reason)
                and none == "auction \194\183 AH 12s 35c (13s 0c ea) -> bank alt",
            tostring(none) .. "  (row: "
                .. tostring(type(noCapRow) == "table" and noCapRow.reason or "no row") .. ")")
        local noprice = why(ns, "Festival Tent")
        check("[3] a cap with no quote prints `no price`, never a number",
            type(noprice) == "string" and has(noprice, "your own call, cap 12s: no price"),
            tostring(noprice))
    end

    -- ================================================================== 4
    -- Unknown and ambiguous: the index's sentence, VERBATIM (compare against the
    -- index's own return -- a re-worded copy would fail this even if it read
    -- the same).
    do
        local ns = world(files, { me = "Brinwen", bags = { SILK_A, SILK_B, BANDAGE } })
        ns.ItemIndex.Resolve("Silk Cloth")            -- build the index first
        local _, unknownSentence = ns.ItemIndex.Resolve("Zz Nonexistent Widget")
        local line = why(ns, "Zz Nonexistent Widget")
        check("[4] an unknown name prints the index's own sentence, unchanged",
            type(line) == "string" and line == unknownSentence, tostring(line))
        local ambigSentence = select(2, ns.ItemIndex.Resolve("Silk Cloth"))
        local ambig = why(ns, "Silk Cloth")
        check("[4] an ambiguous name prints the index's own sentence, unchanged",
            type(ambig) == "string" and ambig == ambigSentence, tostring(ambig))
        check("[4] ...and that sentence is the `N items match - pick one` one",
            type(ambigSentence) == "string" and has(ambigSentence, "items match")
                and has(ambigSentence, "pick one"), tostring(ambigSentence))
        -- pin 4's string, verbatim: the index's spelling, not a re-worded copy
        check("[4] ...pinned: \"2 items match 'Silk Cloth' - pick one\"",
            ambig == "2 items match 'Silk Cloth' - pick one", tostring(ambig))
        check("[4] ...and unknown is the index's `no item named ... yet` sentence",
            type(line) == "string" and line:match(
                "^no item named 'Zz Nonexistent Widget' yet %(the index knows %d+ items%)$")
                ~= nil, tostring(line))
    end

    -- ================================================================== 5
    -- No price / no reading: an unknown number is never `0c`.
    do
        local ns = world(files, { me = "Brinwen", bags = { BANDAGE } })
        -- no pass has run: the dump never scans, and neither does this
        local before = why(ns, "Mageweave Bandage")
        check("[5] with no judged pass the answer is `no reading yet`, not a decision",
            type(before) == "string" and has(before, "no reading yet"), tostring(before))
        ns.Judge:Verdicts()
        check("[5] ...and after one pass the same item answers",
            why(ns, "Mageweave Bandage") == "vendor \194\183 AH nets 26s 4c - under 2x vendor (52s 72c)",
            tostring(why(ns, "Mageweave Bandage")))
        -- an item the index knows but the bags do not: no row, no invented price.
        -- A numeric id resolves without the index (Resolve's first branch), so
        -- this is the honest "not in the bags" probe.
        local other = why(ns, "4306")
        check("[5] an item with no row says `no reading yet` and never `0c`",
            type(other) == "string" and has(other, "no reading yet")
                and not has(other, "0c"), tostring(other))
        -- an ORDER whose quote is unknown: the cap clause says `no price`, and a
        -- number nobody has must never read as a real 0 copper quote.
        local ns2 = world(files, {
            me = "Brinwen", bags = { TENT_NOPRICE }, ordersOn = true,
            orders = { { toon = "Brinwen", id = TENT_NOPRICE, qty = 5, cap = 1200 } },
        })
        ns2.Judge:Verdicts()
        local unpriced = why(ns2, "Festival Tent")
        check("[5] an unpriced order prints `no price` and never `0c`",
            type(unpriced) == "string" and has(unpriced, "no price")
                and not has(unpriced, "0c"), tostring(unpriced))
    end

    -- ================================================================== 6
    -- The usage line: no argument names the two inputs (a link and a name).
    do
        local ns = world(files, { me = "Brinwen", bags = { BANDAGE } })
        chat = {}
        _G.SlashCmdList.FACTEUR("why")
        local line = chat[1] or ""
        check("[6] /fac why with no argument prints ONE usage line naming a link and a name",
            #chat == 1 and has(line, "/fac why") and has(line, "link") and has(line, "name"),
            table.concat(chat, " | "))
    end

    -- ================================================================== 7
    -- It never writes: an override set before every call above is still the same
    -- table, the same size, and the same content.
    do
        local ns = world(files, { me = "Brinwen", bags = { BANDAGE, WATER } })
        ns.Judge:SetOverride(BANDAGE, "mail", "Brinwen")   -- refused: that's you
        ns.Judge:SetOverride(WATER, "keep", nil)
        ns.Judge:Verdicts()
        local before = overrideCount(ns)
        why(ns, "Mageweave Bandage")
        why(ns, "Enchanted Water")
        why(ns, "Zz Nonexistent Widget")
        why(ns, tostring(BANDAGE))
        why(ns, "why")
        local after = overrideCount(ns)
        check("[7] ns.db.overrides is unchanged across every why call (size pinned)",
            before == after and before == 1 and ns.db.overrides[WATER] ~= nil
                and ns.db.overrides[BANDAGE] == nil,
            ("before=%d after=%d bandage=%s water=%s"):format(before, after,
                tostring(ns.db.overrides[BANDAGE]), tostring(ns.db.overrides[WATER] ~= nil)))
    end

    out(("\n%d passed, %d failure(s)"):format(passes, failures))
    if failures > 0 then error("qm240 failures: " .. failures) end
end

_G.RUN = run
