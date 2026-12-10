-- syndicator.lua -- QM-012 evidence: destination awareness from Syndicator's
-- READ-ONLY API (hints only), and the one-line fill summary.
--
--   node run.js <addonDir> harness.lua syndicator.lua
--
-- What it proves:
--   [1] Syndicator.API present -> mail rows carry "Coppergate has 40 [already
--       stocked]", the verdict/reason/to are unchanged, the row widget draws the
--       hint, and no ns.Call error or miss was recorded.
--   [2] Syndicator absent -> no hint at all, Status() == "off" AND the ns.Call
--       counters stay at zero (a hint must never move /fac debug's numbers).
--   [3] Syndicator's API throws -> silent degrade: no hint, no throw, counters
--       still zero, Status() still reports the API as present.
--   [4] The 2x rule is the boundary: held = 2x send hints, held = 2x send - 1
--       does not.
--   [5] A real Fill (real pickup/attach path, modelled on MailFrame.lua) prints
--       ONE summary line whose counts come from the fill: "2 attached for
--       Coppergate: 2 stacks (x12 Linen Cloth)".
--   [6] Mail:FillSummary itself: names, aggregation, "+N more", nil when empty.
--   [7] QM-020f: Held = bags + bank + mail (equipped/auctions/void excluded),
--       through Held(), Short() and the stocked hint.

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

local made = {}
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
    made = {}
    local realCreate = _G.CreateFrame
    override("CreateFrame", function(...)
        local w = realCreate(...)
        made[#made + 1] = w
        return w
    end)
    local ns = {}
    for _, f in ipairs(files) do LoadFile(f, ns) end
    return ns
end

-- --------------------------------------------------------------- the worlds

--- Plant Syndicator's documented read-only API. `answer` is called as
--- answer(itemID) and returns whatever GetInventoryInfoByItemID returns.
local function plantSyndicator(answer, opts)
    opts = opts or {}
    override("Syndicator", {
        API = {
            GetInventoryInfoByItemID = function(itemID)
                if opts.throws then error("syndicator exploded") end
                if opts.calls then opts.calls[#opts.calls + 1] = itemID end
                return answer(itemID)
            end,
            IsReady = function() return opts.ready ~= false end,
        },
    })
end

--- A holding record the way Syndicator's ItemSummaries:GetTooltipInfo builds it.
local function holds(toon, bags, bank, mail)
    return { characters = {
        { character = toon, realmNormalized = "Realm", className = "PALADIN", race = "Human",
          sex = 2, bags = bags or 0, bank = bank or 0, mail = mail or 0,
          equipped = 0, void = 0, auctions = 0 },
    }, guilds = {} }
end

--- A small live bag + cursor + Send Mail page, modelled on the calls Mail:Fill
--- makes (C_Container, CursorHasItem/ClearCursor, ClickSendMailItemButton,
--- HasSendMailItem/GetSendMailItem). Enough for whole stacks, no splitting.
local function buildMailWorld(slots, chat)
    local bags = { [0] = { size = 8, slots = slots or {} }, [1] = { size = 4, slots = {} } }
    local timers, tick = {}, 0
    local cursor, attached = nil, {}
    local ITEM = { [2589] = "Linen Cloth", [2770] = "Copper Ore", [765] = "Silverleaf",
        [13931] = "Nightfin Soup" }
    local function link(id) return ("|cff9d9d9d|Hitem:%d::::::::::|h[%s]|h|r"):format(id, ITEM[id] or "?") end

    override("GetTime", function() return 1000 + tick end)
    override("InCombatLockdown", function() return false end)
    override("C_Timer", { After = function(_, fn) timers[#timers + 1] = fn end })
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
        PickupContainerItem = function(b, s)
            local st = bags[b] and bags[b].slots[s]
            if cursor or not st or st.locked then return end
            st.locked = true
            cursor = { bag = b, slot = s, id = st.id, count = st.count }
        end,
    })
    override("C_Item.GetItemInfo", function(id)
        local name = ITEM[id]
        if not name then return nil end
        return name, link(id), 1, 1, 1, "Trade Goods", "x", 20, "", "icon", 1, 7, 5, 0, 0, 0, false
    end)
    override("CursorHasItem", function() return cursor ~= nil end)
    override("ClearCursor", function()
        if cursor and cursor.bag then
            local st = bags[cursor.bag].slots[cursor.slot]
            if st then st.locked = false end
        end
        cursor = nil
    end)
    override("HasSendMailItem", function(i) return attached[i] ~= nil end)
    override("GetSendMailItem", function(i)
        local a = attached[i]
        if not a then return nil end
        return ITEM[a.id] or "?", a.id, "icon", a.count, 1
    end)
    override("ClickSendMailItemButton", function(i)
        if not cursor or attached[i] then return end
        attached[i] = { id = cursor.id, count = cursor.count, fromBag = cursor.bag,
            fromSlot = cursor.slot }
        cursor = nil
    end)
    _G.CreateFrame("Frame", "MailFrame", UIParent)
    _G.CreateFrame("EditBox", "SendMailNameEditBox", UIParent)
    _G.CreateFrame("EditBox", "SendMailSubjectEditBox", UIParent)

    return {
        bags = bags,
        attached = attached,
        pump = function(maxTicks)
            for _ = 1, (maxTicks or 80) do
                local fn = table.remove(timers, 1)
                if not fn then return end
                tick = tick + 1
                fn()
            end
        end,
    }
end

--- Every row widget the window built, by the text it drew (#N rows on screen).
local function drawnRows()
    local rows = {}
    for _, w in ipairs(made) do
        local hint, reason = w.hint, w.reason
        if hint and reason and type(reason.GetText) == "function" then
            rows[#rows + 1] = { hint = hint, reason = reason, label = w.label }
        end
    end
    return rows
end

local function hintFor(rows, reasonNeedle, labelNeedle)
    for _, r in ipairs(rows) do
        if has(r.reason:GetText(), reasonNeedle)
            and (not labelNeedle or has(r.label:GetText(), labelNeedle)) then
            return r
        end
    end
end

--- Run fn and say whether it moved the ns.Call counters at all (errors and
--- misses). A hint read must never move them -- that is the house rule.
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
    -- API present: two 6-stacks of cloth pile up for Coppergate, who holds 40.
    reset()
    do
        local chat = {}
        local calls = {}
        plantSyndicator(function() return holds("Coppergate", 40, 0, 0) end, { calls = calls })
        local w = buildMailWorld({ [1] = { id = 2589, count = 6 }, [2] = { id = 2589, count = 6 } }, chat)
        local ns = loadFresh(files)
        ns.Alts:Set("bank", "Coppergate")
        -- QM-023: cloth has no automatic bank-alt route any more (materials are
        -- sold), so the mail row this scenario hints is the PLAYER's own call.
        ns.Judge:SetOverride(2589, "mail", "Coppergate")

        check("[1] Syndicator is detected", ns.Synd.Available() == true, tostring(ns.Synd.Available()))
        check("[1] Status names the API", ns.Synd.Status() == "on", ns.Synd.Status())

        local rows = ns.Judge:Verdicts()
        local hinted, plain = 0, 0
        for _, row in ipairs(rows) do
            if row.verdict == "mail" and row.to == "Coppergate" then
                if row.stockHint then hinted = hinted + 1 else plain = plain + 1 end
            end
        end
        check("[1] both cloth stacks carry the hint", hinted == 2 and plain == 0,
            tostring(hinted) .. "/" .. tostring(plain))
        local clothRow
        for _, row in ipairs(rows) do
            if row.entry.itemID == 2589 then clothRow = row break end
        end
        check("[1] the hint reads 'Coppergate has 40 [already stocked]'",
            clothRow and clothRow.stockHint == "Coppergate has 40 [already stocked]",
            clothRow and clothRow.stockHint)
        check("[1] verdict, reason and target are untouched (the hint adds nothing)",
            clothRow and clothRow.verdict == "mail" and clothRow.reason == "You set this"
            and clothRow.to == "Coppergate",
            clothRow and (clothRow.verdict .. "/" .. tostring(clothRow.reason)))
        check("[1] one API call per (toon, item), not per stack", #calls == 1, #calls)
        local quiet, detail = quietRun(ns, function() ns.Synd:Annotate(ns.Judge.last.rows) end)
        check("[1] reading the hint moves no ns.Call counter", quiet, detail)
        check("[1] the API call is never recorded as a miss",
            ns.CallStats().missingNames["Syndicator.API.GetInventoryInfoByItemID"] == nil)

        -- The window: the row draws the hint, a keep row does not.
        ns.Main:Toggle()
        OpenEverySection(ns)        -- QM-088: the window opens folded except LOOK
        local drawn = drawnRows()
        local clothRowWidget = hintFor(drawn, "You set this", "Linen Cloth")
        -- QM-017: the grouped Linen row now carries its stack subtext after the
        -- stock hint; the stock hint itself is unchanged and still first.
        check("[1] the mail row widget draws the hint",
            clothRowWidget and clothRowWidget.hint:IsShown()
            and has(clothRowWidget.hint:GetText(), "Coppergate has 40 [already stocked]")
            and has(clothRowWidget.hint:GetText(), "12 total in 2 stacks"),
            clothRowWidget and tostring(clothRowWidget.hint:GetText()))
        check("[1] the reason column still says why", clothRowWidget
            and clothRowWidget.reason:GetText() == "You set this",
            clothRowWidget and clothRowWidget.reason:GetText())

        -- The /fac debug paste carries it too.
        local dbg = ns.Debug.Build()
        check("[1] /fac debug rows prints the hint after the reason",
            has(dbg, "You set this Coppergate has 40 [already stocked]"), "no hint in the verdicts section")
        check("[1] /fac debug mail says synd=on", has(dbg, "synd=on"), "no synd= line")
    end

    -- ================================================================== 2
    -- Syndicator absent: the feature vanishes, and so do its counters.
    reset()
    do
        local chat = {}
        buildMailWorld({ [1] = { id = 2589, count = 6 } }, chat)
        local ns = loadFresh(files)
        ns.Alts:Set("bank", "Coppergate")
        -- QM-023: cloth has no automatic bank-alt route any more (materials are
        -- sold), so the mail row this scenario hints is the PLAYER's own call.
        ns.Judge:SetOverride(2589, "mail", "Coppergate")

        check("[2] Syndicator is not detected", ns.Synd.Available() == false,
            tostring(ns.Synd.Available()))
        check("[2] Status says off", ns.Synd.Status() == "off", ns.Synd.Status())
        local rows = ns.Judge:Verdicts()
        local hinted = 0
        for _, row in ipairs(rows) do if row.stockHint then hinted = hinted + 1 end end
        check("[2] no row is hinted", hinted == 0, hinted)
        check("[2] still judges + mails as before", rows[1] and rows[1].verdict == "mail"
            and rows[1].to == "Coppergate", rows[1] and rows[1].verdict)
        local quiet, detail = quietRun(ns, function() ns.Synd:Annotate(ns.Judge.last.rows) end)
        check("[2] an absent Syndicator moves no ns.Call counter", quiet, detail)
        check("[2] the absent API is never recorded as a miss",
            ns.CallStats().missingNames["Syndicator.API.GetInventoryInfoByItemID"] == nil,
            tostring(ns.CallStats().missingNames["Syndicator.API.GetInventoryInfoByItemID"]))
        check("[2] an absent API is never even asked for",
            ns.Synd.Held("Coppergate", 2589) == nil
            and ns.CallStats().missingNames["Syndicator.API.GetInventoryInfoByItemID"] == nil,
            ns.CallStats().missing)
        check("[2] /fac debug mail says synd=off", has(ns.Debug.Build(), "synd=off"), "no synd= line")
    end

    -- ================================================================== 3
    -- Syndicator present but throwing: silent degrade.
    reset()
    do
        local chat = {}
        plantSyndicator(nil, { throws = true })
        buildMailWorld({ [1] = { id = 2589, count = 6 } }, chat)
        local ns = loadFresh(files)
        ns.Alts:Set("bank", "Coppergate")
        -- QM-023: cloth has no automatic bank-alt route any more (materials are
        -- sold), so the mail row this scenario hints is the PLAYER's own call.
        ns.Judge:SetOverride(2589, "mail", "Coppergate")

        local ok, rows = pcall(function() return ns.Judge:Verdicts() end)
        check("[3] a throwing API does not break the scan", ok and type(rows) == "table", tostring(rows))
        local hinted = 0
        for _, row in ipairs(rows or {}) do if row.stockHint then hinted = hinted + 1 end end
        check("[3] no hint from a broken API", hinted == 0, hinted)
        local quiet, detail = quietRun(ns, function() ns.Synd:Annotate(ns.Judge.last.rows) end)
        check("[3] the throw is not counted as an ns.Call error", quiet, detail)
        check("[3] nothing was printed into chat", #chat == 0,
            table.concat(chat, " | "))
        check("[3] the verdict is still the plain one",
            rows and rows[1] and rows[1].verdict == "mail" and rows[1].reason == "You set this",
            rows and rows[1] and tostring(rows[1].reason))
    end

    -- ================================================================== 4
    -- The 2x boundary: 12 held for a 6-stack hints, 11 does not.
    reset()
    do
        local chat = {}
        local held = 12
        plantSyndicator(function() return holds("Coppergate", held, 0, 0) end)
        buildMailWorld({ [1] = { id = 2589, count = 6 } }, chat)
        local ns = loadFresh(files)
        ns.Alts:Set("bank", "Coppergate")
        -- QM-023: cloth has no automatic bank-alt route any more (materials are
        -- sold), so the mail row this scenario hints is the PLAYER's own call.
        ns.Judge:SetOverride(2589, "mail", "Coppergate")
        local rows = ns.Judge:Verdicts()
        check("[4] held = 2x send -> hinted", rows[1].stockHint ~= nil, rows[1].stockHint)
        check("[4] ...and says 12", has(rows[1].stockHint or "", "has 12"), rows[1].stockHint)

        held = 11
        ns.Synd.Invalidate()
        local again = ns.Judge:Verdicts()
        check("[4] held = 2x send - 1 -> not hinted", again[1].stockHint == nil,
            again[1].stockHint)

        held = 0
        ns.Synd.Invalidate()
        local zero = ns.Judge:Verdicts()
        check("[4] a target with none held is never hinted", zero[1].stockHint == nil,
            zero[1].stockHint)
    end

    -- ================================================================== 5
    -- A real Fill prints ONE line, and its counts come from the fill.
    reset()
    do
        local chat = {}
        plantSyndicator(function() return holds("Coppergate", 0, 0, 0) end)
        local w = buildMailWorld({ [1] = { id = 2589, count = 6 }, [2] = { id = 2589, count = 6 } }, chat)
        local ns = loadFresh(files)
        ns.Alts:Set("bank", "Coppergate")
        -- QM-023: cloth has no automatic bank-alt route any more (materials are
        -- sold), so the mail row this scenario hints is the PLAYER's own call.
        ns.Judge:SetOverride(2589, "mail", "Coppergate")

        ns.Main:Toggle()
        OpenEverySection(ns)        -- QM-088: the window opens folded except LOOK
        ns.Main.FillMail()
        w.pump()

        check("[5] both stacks are on the mail page", w.attached[1] and w.attached[2]
            and w.attached[1].count == 6 and w.attached[2].count == 6,
            tostring(w.attached[1] and w.attached[1].count) .. "/"
            .. tostring(w.attached[2] and w.attached[2].count))
        local summary
        for _, line in ipairs(chat) do
            if has(line, "attached for Coppergate") then summary = line end
        end
        check("[5] one confirmation line names the fill's stacks and counts",
            has(summary, "2 attached for Coppergate: 2 stacks (x12 Linen Cloth)"), summary)
        local count = 0
        for _, line in ipairs(chat) do
            if has(line, "attached for") then count = count + 1 end
        end
        check("[5] exactly one such line, not one per stack", count == 1, count)
    end

    -- ================================================================== 6
    -- Mail:FillSummary on its own: names, aggregation, cap, empty.
    reset()
    do
        plantSyndicator(function() return holds("Coppergate", 0, 0, 0) end)
        buildMailWorld({}, {})
        local ns = loadFresh(files)
        local function step(name, count, result)
            return { link = ("|cff9d9d9d|Hitem:1::::::::::|h[%s]|h|r"):format(name),
                result = result or "attached", attachedCount = count }
        end
        check("[6] names and counts come from the steps",
            ns.Mail:FillSummary({ step("Feathered Arrow", 27), step("Linen Cloth", 5) })
            == "2 stacks (x27 Feathered Arrow, x5 Linen Cloth)",
            tostring(ns.Mail:FillSummary({ step("Feathered Arrow", 27), step("Linen Cloth", 5) })))
        check("[6] the same item twice is one entry, summed",
            ns.Mail:FillSummary({ step("Linen Cloth", 6), step("Linen Cloth", 6) })
            == "2 stacks (x12 Linen Cloth)",
            tostring(ns.Mail:FillSummary({ step("Linen Cloth", 6), step("Linen Cloth", 6) })))
        check("[6] a pulled-back or skipped stack is not counted",
            ns.Mail:FillSummary({ step("Linen Cloth", 6),
                step("Linen Cloth", 6, "pulled back: attached 47, wanted 6") })
            == "1 stack (x6 Linen Cloth)",
            tostring(ns.Mail:FillSummary({ step("Linen Cloth", 6),
                step("Linen Cloth", 6, "pulled back: attached 47, wanted 6") })))
        local five = { step("A", 1), step("B", 1), step("C", 1), step("D", 1), step("E", 1) }
        check("[6] more than four names ends in '+1 more'",
            ns.Mail:FillSummary(five) == "5 stacks (x1 A, x1 B, x1 C, x1 D, +1 more)",
            tostring(ns.Mail:FillSummary(five)))
        check("[6] nothing attached -> nil", ns.Mail:FillSummary({}) == nil,
            tostring(ns.Mail:FillSummary({})))
        check("[6] a nil step list -> nil", ns.Mail:FillSummary(nil) == nil,
            tostring(ns.Mail:FillSummary(nil)))
    end

    -- ================================================================== 7
    -- QM-020f: what counts as "held". [4] only ever planted bags, so dropping
    -- the mail term from Held (A5) stayed green in this suite. A record with a
    -- different number in EVERY field pins the sum: bags + bank + mail, and
    -- equipped / auctions / void left out. Both readers are checked: the
    -- hint's Held(), and the QM-020a Short() shortfall.
    reset()
    do
        local function record(toon)
            return { characters = {
                { character = toon, realmNormalized = "Realm", className = "PALADIN", race = "Human",
                  sex = 2, bags = 3, bank = 4, mail = 5, equipped = 100, auctions = 200, void = 400 },
            }, guilds = {} }
        end
        plantSyndicator(function() return record("Coppergate") end)
        buildMailWorld({ [1] = { id = 2589, count = 6 } }, {})
        local ns = loadFresh(files)
        -- QM-096: NOT Coppergate -- the toon this block does its arithmetic on
        -- has to stay a roster member, and a bank alt is never reported short.
        -- The exclusion is proved at the end of this block.
        ns.Alts:Set("bank", "Vaultbank")
        ns.db.known = { Coppergate = true }        -- the arithmetic fixture's name source
        -- QM-023: cloth has no automatic bank-alt route any more (materials are
        -- sold), so the mail row this scenario hints is the PLAYER's own call.
        ns.Judge:SetOverride(2589, "mail", "Coppergate")
        check("[7] Held = bags 3 + bank 4 + mail 5 = 12 (equipped/auctions/void left out)",
            ns.Synd.Held("Coppergate", 2589) == 12, tostring(ns.Synd.Held("Coppergate", 2589)))
        local list, why = ns.Synd.Short(2589, 20)
        local bank
        for _, e in ipairs(type(list) == "table" and list or {}) do
            if e.name == "Coppergate" then bank = e end
        end
        check("[7] Short(): the same toon is 8 short of 20 (held 12, not 7 or 112)",
            bank ~= nil and bank.held == 12 and bank.short == 8,
            bank and (tostring(bank.held) .. "/" .. tostring(bank.short)) or tostring(why))
        local rows = ns.Judge:Verdicts()
        check("[7] a 6-stack mailed to it is hinted: 12 held is exactly 2x the 6 sent",
            rows[1] and has(rows[1].stockHint, "has 12 [already stocked]"),
            rows[1] and tostring(rows[1].stockHint))
        -- QM-096: the bank alt has no record at all (short 20 on paper) and is
        -- still not on the roster -- the sink is never told it needs stock.
        local seenBank = false
        for _, e in ipairs(type(list) == "table" and list or {}) do
            if e.name == "Vaultbank" then seenBank = true end
        end
        check("[7] ...and the bank alt is not reported short", not seenBank)
    end

    -- ================================================================== 8
    -- QM-193: the DESTINATION's own per-character floor caps the delivery.
    -- Field report (live 71346, addon 0.29.32): the bank alt attached two 20x
    -- Nightfin Soup stacks to Brinwen, who already held 47 against a STOCK floor
    -- of 20, and chat said "2 attached ... (x40)". The hint knew; nothing capped.
    reset()
    do
        local chat = {}
        local calls = {}
        plantSyndicator(function() return holds("Brinwen Stonecursed", 47, 0, 0) end,
            { calls = calls })
        local w = buildMailWorld(
            { [1] = { id = 13931, count = 20 }, [2] = { id = 13931, count = 20 } }, chat)
        local ns = loadFresh(files)
        ns.Alts:Set("bank", "Amelia")
        local held, key = ns.Orders.SetHold("Brinwen Stonecursed", 13931, 20)
        check("[8] the destination's floor is the per-character hold", held == true and key == "brinwen",
            tostring(held) .. "/" .. tostring(key))
        ns.Judge:SetOverride(13931, "mail", "Brinwen Stonecursed")

        local rows = ns.Judge:Verdicts()
        check("[8] both stacks are still mail rows to Brinwen (never hidden)",
            rows[1] and rows[2] and rows[1].verdict == "mail" and rows[2].verdict == "mail"
            and rows[1].to == "Brinwen Stonecursed" and rows[2].to == "Brinwen Stonecursed"
            and rows[1].reason == "You set this" and rows[2].reason == "You set this",
            rows[1] and (tostring(rows[1].verdict) .. "/" .. tostring(rows[1].to)
                .. "/" .. tostring(rows[1].reason)))
        check("[8] the override still chooses WHO, the floor chooses HOW MUCH",
            rows[1].sendCount == 0 and rows[2].sendCount == 0,
            tostring(rows[1].sendCount) .. "/" .. tostring(rows[2].sendCount))
        check("[8] the row names the gate that fired (held 47, floor 20)",
            rows[1].stockHint == "Brinwen has 47, floor 20 - nothing to send",
            tostring(rows[1].stockHint))
        check("[8] one Syndicator call per (toon, item) for the whole pass",
            #calls == 1, #calls)
        local to, items = ns.Judge:FirstDeliveryFrom(rows)
        check("[8] FirstDeliveryFrom attaches nothing", to == nil and items == nil,
            tostring(to) .. "/" .. tostring(items))

        ns.Main:Toggle()
        OpenEverySection(ns)
        local drawn = drawnRows()
        local cappedRow = hintFor(drawn, "You set this", "Nightfin Soup")
        check("[8] the row widget draws the gate sentence",
            cappedRow and has(cappedRow.hint:GetText(), "Brinwen has 47, floor 20 - nothing to send"),
            cappedRow and tostring(cappedRow.hint:GetText()))

        ns.Main.FillMail()
        w.pump()
        check("[8] not one attachment reaches the mail page",
            next(w.attached) == nil, tostring(next(w.attached)))
        local said, claimed = false, false
        for _, line in ipairs(chat) do
            if has(line, "Brinwen has 47, floor 20 - nothing to send") then said = true end
            if has(line, "attached for") then claimed = true end
        end
        check("[8] the chat names the gate, and never claims a fill",
            said and not claimed, table.concat(chat, " | ") .. "")
        local dbg = ns.Debug.Build("mail")
        check("[8] /fac debug mail reports the cap as the reason",
            has(dbg, "canFill=false reason=Brinwen has 47, floor 20 - nothing to send"), dbg)
        check("[8] /fac debug rows prints the sentence after the reason",
            has(dbg, "You set this Brinwen has 47, floor 20 - nothing to send"),
            "no cap sentence in the verdicts section")
    end

    -- ================================================================== 9
    -- QM-193: the budget is ONE number per (toon, item), spent in row order: a
    -- toon that holds none gets exactly its floor (20) -- one full stack -- and
    -- the second stack stays in the bags, said out loud. And the floor is never
    -- derived from minPerToon or from the "*" account row: those are the
    -- everyone-floor, a different model.
    reset()
    do
        local chat = {}
        local calls = {}
        plantSyndicator(function() return holds("Brinwen Stonecursed", 0, 0, 0) end,
            { calls = calls })
        local w = buildMailWorld(
            { [1] = { id = 13931, count = 20 }, [2] = { id = 13931, count = 20 } }, chat)
        local ns = loadFresh(files)
        ns.Alts:Set("bank", "Amelia")
        -- The floor read is the per-character hold ONLY: fixture 8 sets no
        -- everyone-floor at all and still caps, so a cap reading
        -- ns.db.minPerToon could never satisfy it (mutant 2 pins that).
        ns.Orders.SetHold("Brinwen Stonecursed", 13931, 20)
        ns.Judge:SetOverride(13931, "mail", "Brinwen Stonecursed")

        local rows = ns.Judge:Verdicts()
        check("[9] the first stack carries its whole 20", rows[1].sendCount == nil,
            tostring(rows[1].sendCount))
        check("[9] the second stack is spent and says so",
            rows[2].sendCount == 0
            and rows[2].stockHint == "Brinwen has 0, floor 20 - covered by this fill",
            tostring(rows[2].sendCount) .. "/" .. tostring(rows[2].stockHint))
        local to, items = ns.Judge:FirstDeliveryFrom(rows)
        check("[9] the fill carries exactly one 20-stack",
            to == "Brinwen Stonecursed" and #items == 1 and items[1].count == 20
            and items[1].split == false,
            items and (tostring(#items) .. "x" .. tostring(items[1] and items[1].count)))

        ns.Main:Toggle()
        OpenEverySection(ns)
        ns.Main.FillMail()
        w.pump()
        check("[9] exactly one stack lands on the mail page",
            w.attached[1] and w.attached[1].count == 20 and w.attached[2] == nil,
            tostring(w.attached[1] and w.attached[1].count) .. "/" .. tostring(w.attached[2]))
        local covered = false
        for _, line in ipairs(chat) do
            if has(line, "Brinwen has 0, floor 20 - covered by this fill") then covered = true end
        end
        check("[9] the chat says what stayed behind and why", covered, table.concat(chat, " | "))
        -- The 20 that stayed is still in the bags, unlocked.
        check("[9] the second stack is untouched in the bags",
            w.bags[0].slots[2] and w.bags[0].slots[2].count == 20
            and not w.bags[0].slots[2].locked,
            w.bags[0].slots[2] and tostring(w.bags[0].slots[2].count))
    end

    -- ================================================================== 10
    -- QM-193: a SOFT neighbour. With Syndicator absent (or throwing) `held` is
    -- UNKNOWN, not 0: nothing is capped, the player's override still mails, and
    -- the row says which number is missing. Making Syndicator required would be
    -- a silent refusal -- that is what the held-unknown mutant pins.
    reset()
    do
        local chat = {}
        local w = buildMailWorld(
            { [1] = { id = 13931, count = 20 }, [2] = { id = 13931, count = 20 } }, chat)
        local ns = loadFresh(files)
        ns.Alts:Set("bank", "Amelia")
        ns.Orders.SetHold("Brinwen Stonecursed", 13931, 20)
        ns.Judge:SetOverride(13931, "mail", "Brinwen Stonecursed")

        local rows = ns.Judge:Verdicts()
        check("[10] no Syndicator: nothing is capped (the override stands)",
            rows[1].sendCount == nil and rows[2].sendCount == nil,
            tostring(rows[1].sendCount) .. "/" .. tostring(rows[2].sendCount))
        check("[10] the row says which number is missing",
            rows[1].stockHint == "Brinwen: floor 20, held unknown",
            tostring(rows[1].stockHint))
        local to, items = ns.Judge:FirstDeliveryFrom(rows)
        check("[10] both stacks still ride", to == "Brinwen Stonecursed" and #items == 2,
            items and tostring(#items))
        ns.Main:Toggle()
        OpenEverySection(ns)
        ns.Main.FillMail()
        w.pump()
        check("[10] the mail page got both stacks",
            w.attached[1] and w.attached[2] and w.attached[1].count == 20
            and w.attached[2].count == 20,
            tostring(w.attached[1] and w.attached[1].count) .. "/"
                .. tostring(w.attached[2] and w.attached[2].count))
        local labelled = 0
        for _, row in ipairs(rows) do
            if row.stockHint == "Brinwen: floor 20, held unknown" then labelled = labelled + 1 end
        end
        check("[10] every row carries the unknown label", #rows == 2 and labelled == 2, labelled)
    end

    -- ================================================================== 11
    -- QM-193: Syndicator throwing is the same answer as absent -- no cap, no
    -- error, labelled. (A hint subsystem must never break a scan.)
    reset()
    do
        local chat = {}
        plantSyndicator(function() return nil end, { throws = true })
        buildMailWorld({ [1] = { id = 13931, count = 20 } }, chat)
        local ns = loadFresh(files)
        ns.Alts:Set("bank", "Amelia")
        ns.Orders.SetHold("Brinwen Stonecursed", 13931, 20)
        ns.Judge:SetOverride(13931, "mail", "Brinwen Stonecursed")
        local rows = ns.Judge:Verdicts()
        check("[11] a throwing Syndicator mails as today, labelled",
            rows[1].sendCount == nil
            and rows[1].stockHint == "Brinwen: floor 20, held unknown",
            tostring(rows[1].sendCount) .. "/" .. tostring(rows[1].stockHint))
        check("[11] ...and records no ns.Call error",
            ns.CallStats().errors == 0, ns.CallStats().errors)
    end

    -- ================================================================== 12
    -- QM-195: "the API answered and this toon holds none" and "the API could not
    -- answer" are two facts, never one nil. The neighbour soft-dependency rule
    -- gives four states, each with its own answer:
    --   absent          -> nil  (no Syndicator at all)
    --   throwing        -> nil  (it broke; a hint is never worth an error frame)
    --   changed shape   -> nil  (the answer carries no `characters` table)
    --   answered, no row-> 0    (a real zero: the list IS there)
    -- The field report behind this: Brinwen's STOCK row for Clamlette Surprise
    -- read `have ?` / `short ?` while Syndicator had answered the item with a
    -- list that simply had no Brinwen record in it.
    reset()
    do
        local ns = loadFresh(files)
        check("[12] absent: nil, and Status says off",
            ns.Synd.Available() == false and ns.Synd.Held("Coppegate", 2589) == nil
            and ns.Synd.Status() == "off",
            tostring(ns.Synd.Held("Coppegate", 2589)) .. "/" .. tostring(ns.Synd.Status()))
    end
    reset()
    do
        plantSyndicator(function() return holds("Coppegate", 3) end, { throws = true })
        local ns = loadFresh(files)
        check("[12] throwing: nil, never 0", ns.Synd.Held("Coppegate", 2589) == nil,
            tostring(ns.Synd.Held("Coppegate", 2589)))
    end
    reset()
    do
        plantSyndicator(function() return { guilds = {} } end)
        local ns = loadFresh(files)
        check("[12] a changed shape (no `characters` table): nil, never 0",
            ns.Synd.Held("Coppegate", 2589) == nil,
            tostring(ns.Synd.Held("Coppegate", 2589)))
    end
    reset()
    do
        -- The answer IS a list (Vaultbank's 3 units are in it) and Coppegate has
        -- no record in it: the player's exact fact, at the unit level.
        plantSyndicator(function() return holds("Vaultbank", 3) end)
        local ns = loadFresh(files)
        check("[12] answered, no record for the toon: 0 (a real zero, not unknown)",
            ns.Synd.Held("Coppegate", 2589) == 0,
            tostring(ns.Synd.Held("Coppegate", 2589)))
        check("[12] ...and the toon who IS in the list still answers his own sum",
            ns.Synd.Held("Vaultbank", 2589) == 3, tostring(ns.Synd.Held("Vaultbank", 2589)))
    end
    reset()
    do
        -- Synd.Stock's own rule (an empty `characters` list is an answer) is the
        -- same fact seen per toon: 0, not nil.
        plantSyndicator(function() return { characters = {}, guilds = {} } end)
        local ns = loadFresh(files)
        check("[12] an EMPTY characters list is an answer: 0",
            ns.Synd.Held("Coppegate", 2589) == 0,
            tostring(ns.Synd.Held("Coppegate", 2589)))
    end

    out(("\n%d passed, %d failed"):format(passes, failures))
    if failures > 0 then error("syndicator failures: " .. failures) end
end

_G.RUN = run
