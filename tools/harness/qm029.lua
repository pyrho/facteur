-- qm029.lua -- QM-029 evidence: the AH category is stock for the bank alt.
-- The player's rule: on ANY character other than the bank alt, an item whose
-- verdict is "auction" is MAILED to the bank alt; on the bank alt itself it
-- stays local (that is where the AH trip happens). Run AFTER harness.lua, it
-- replaces RUN, so it runs alone:
--
--   cd tools/harness && node run.js <addonDir> harness.lua qm029.lua
--
-- Blocks:
--   [1] a non-bank toon: the AH row carries the bank alt (`to`), its whole
--       stack (`sendCount`), the reason ends "-> bank alt", the row is still
--       drawn in the AH section, and FillDelivery/FirstDeliveryFrom/the Fill
--       button/the summary all name the bank alt.
--   [2] the PLAYER path: pressing the Fill mail button hands the bank alt and
--       the AH stacks to Mail:Fill (the button's own OnClick, not a direct call).
--   [3] ON the bank alt: no destination, no self-mail, nothing queued -- the
--       Fill button has no name and pressing it mails nothing.
--   [4] no bank alt set: the row stays local and says so in its hint (exact).
--   [5] a FLOOR on the same item still wins: the floor's allocation replaces
--       the AH row, and no row says "-> bank alt".
--   [6] a player override TO auction follows the category: it routes to the
--       bank alt on another toon and stays local on the bank alt.
--   [7] soulbound / quest rows are untouched (the 0.20.0 regression check).

unpack = unpack or table.unpack
local DOT = "\194\183"   -- U+00B7, the middle dot the CTA label carries (QM-037)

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

local AH_ITEM, QUEST_ITEM, BOUND_ITEM = 40001, 40002, 40003
local ME, BANK = "Demetrius Ironvale", "Amelia Bankerson"
local UNIT = 200000            -- 20g each: clears MIN_NET and the vendor ratio

local INFO = {
    [AH_ITEM]    = { name = "Spare Widget", quality = 1, iLvl = 1, classID = 15,
                     subclassID = 0, equipLoc = "", sell = 5,
                     class = "Miscellaneous", subclass = "Junk" },
    [QUEST_ITEM] = { name = "Grime-Encrusted Ring", quality = 1, iLvl = 1, classID = 12,
                     subclassID = 0, equipLoc = "", sell = 0, class = "Quest", subclass = "Quest" },
    [BOUND_ITEM] = { name = "Bound Rag", quality = 1, iLvl = 1, classID = 15,
                     subclassID = 0, equipLoc = "", sell = 4, bound = true,
                     class = "Miscellaneous", subclass = "Junk" },
}

local function link(id)
    local d = INFO[id]
    return ("|cff9d9d9d|Hitem:%d::::::::::|h[%s]|h|r"):format(id, d and d.name or "?")
end

--- One bag world. `slots` is { [slot] = { id, count, bound } }, `me` the toon.
--- CraftersJournal carries ONE 20g listing for AH_ITEM, so the AH route is
--- what the player sees in game, not a hand-made price.
local function buildWorld(w, chat)
    local size = 8
    local slots = w.slots or {}
    override("GetTime", function() return w.now or 1000 end)
    override("time", function() return w.now or 1000 end)
    override("InCombatLockdown", function() return false end)
    override("GetCurrentKeyBoardFocus", function() return nil end)
    override("IsShiftKeyDown", function() return false end)
    override("print", function(...)
        local parts = {}
        for i = 1, select("#", ...) do parts[#parts + 1] = tostring((select(i, ...))) end
        chat[#chat + 1] = table.concat(parts, " ")
    end)
    override("UnitName", function() return w.me or ME, nil end)
    override("UnitClass", function() return "Warrior", "WARRIOR" end)
    override("UnitFactionGroup", function() return "Alliance", "Alliance" end)
    override("C_GameRules", { GetCurrentGameModeRecordID = function() return 1 end })
    override("C_Timer", { After = function(delay, fn) if fn then fn() end end })
    override("GetInventorySlotInfo", function(name) return 5, name end)
    override("GetInventoryItemLink", function() return nil end)
    override("C_Container", {
        GetContainerNumSlots = function(b) return b == 0 and size or 0 end,
        GetContainerNumFreeSlots = function(b)
            local free = 0
            if b == 0 then
                for s = 1, size do if not slots[s] then free = free + 1 end end
            end
            return free, 0
        end,
        GetContainerItemLink = function(b, s)
            local st = b == 0 and slots[s]
            return st and link(st.id) or nil
        end,
        GetContainerItemInfo = function(b, s)
            local st = b == 0 and slots[s]
            if not st then return nil end
            return { itemID = st.id, stackCount = st.count, quality = 1,
                isBound = st.bound == true, isLocked = false, hyperlink = link(st.id) }
        end,
        PickupContainerItem = function() return nil end,
    })
    override("C_Item.GetItemInfo", function(id)
        local d = INFO[id]
        if not d then return nil end
        return d.name, link(id), d.quality, d.iLvl, d.reqLevel or 1, d.class,
            d.subclass, 20, d.equipLoc or "", "icon", d.sell or 0, d.classID,
            d.subclassID, d.bound and 1 or 0
    end)
    override("C_Item.GetItemInfoInstant", function(id)
        local d = INFO[id]
        if not d then return nil end
        return id, d.class, d.subclass, d.equipLoc or "", "icon", d.classID, d.subclassID
    end)
    override("CraftersJournalDB", { track = {
        ["gm1-Alliance"] = { time = 1000, packed = (";%d:1:%d:sig="):format(AH_ITEM, UNIT) },
    } })
end

--- Every row for one item id.
local function rowsFor(rows, id)
    local list = {}
    for _, r in ipairs(rows or {}) do
        if type(r.entry) == "table" and r.entry.itemID == id then list[#list + 1] = r end
    end
    return list
end

--- The Fill mail button: the one widget PaintMailButton gave a __count.
local function fillButton(created)
    for _, w in ipairs(created or {}) do
        if rawget(w, "__count") ~= nil and rawget(w, "label") then return w end
    end
end

local function textOf(w)
    if not w then return "" end
    local t = w.GetText and w:GetText()
    return type(t) == "string" and t or ""
end

-- ----------------------------------------------------------- window plumbing
local created
local function instrument()
    created = {}
    local base = _G.CreateFrame
    override("CreateFrame", function(kind, name, parent, template)
        local w = base(kind, name, parent, template)
        created[#created + 1] = w
        return w
    end)
end

local function sectionFor(ns, key)
    for _, s in ipairs((ns.Main.LayoutInfo() or {}).sections or {}) do
        if s.key == key then return s end
    end
end

--- "keep=1 mail:Amelia Bankerson=1" -- the sections the window drew, in order.
--- QM-091: this is the string the three toon cases are pinned by.
local function sectionKeys(ns)
    local parts = {}
    for _, s in ipairs((ns.Main.LayoutInfo() or {}).sections or {}) do
        parts[#parts + 1] = s.key .. "=" .. s.count
    end
    return table.concat(parts, " ")
end

-- ------------------------------------------------------------------- cases

local function run(files)
    -- ================================================================== 1
    -- A non-bank toon: the AH row is stock for the bank alt.
    reset()
    do
        local chat = {}
        buildWorld({ me = ME, slots = {
            [1] = { id = AH_ITEM, count = 1 },
            [2] = { id = AH_ITEM, count = 2 },
            [3] = { id = QUEST_ITEM, count = 1 },
            [4] = { id = BOUND_ITEM, count = 1, bound = true },
        } }, chat)
        local ns = loadFresh(files)
        ns.Alts:Set("bank", BANK)

        local okV, verdicts = pcall(ns.Judge.Verdicts, ns.Judge)
        check("[1] judging does not throw", okV == true, tostring(verdicts))
        local rows = okV and verdicts or {}
        local ah = rowsFor(rows, AH_ITEM)

        -- Positive control: the price really routes to the AH first.
        check("[1] fixture: two priced AH stacks", #ah == 2, #ah)
        check("[1] the verdict is still the AH category",
            ah[1] and ah[1].verdict == "auction", ah[1] and ah[1].verdict)
        check("[1] ...with the bank alt as its destination",
            ah[1] and ah[1].to == BANK and ah[2] and ah[2].to == BANK,
            ah[1] and tostring(ah[1].to))
        check("[1] ...and its whole stack as the send count (a mail row's shape)",
            ah[1] and ah[1].sendCount == 1 and ah[2] and ah[2].sendCount == 2
            and ah[1].keepCount == nil and ah[2].keepCount == nil,
            ah[1] and (tostring(ah[1].sendCount) .. "/" .. tostring(ah[1].keepCount)))
        check("[1] the reason keeps the AH value text verbatim",
            ah[1] and type(ah[1].reason) == "string" and ah[1].reason:match("^AH ") ~= nil,
            ah[1] and ah[1].reason)
        check("[1] ...and ends with the destination",
            ah[1] and ah[1].reason:sub(-11) == "-> bank alt", ah[1] and ah[1].reason)
        check("[1] a routed row carries no bank-alt hint",
            ah[1] and ah[1].deHint == nil, ah[1] and tostring(ah[1].deHint))

        -- Delivery: FirstDeliveryFrom is what Fill reads.
        local to, items = ns.Judge:FirstDeliveryFrom(rows)
        check("[1] FirstDeliveryFrom names the bank alt", to == BANK, tostring(to))
        check("[1] ...with both bag stacks", items and #items == 2
            and items[1].slot == 1 and items[1].count == 1
            and items[2].slot == 2 and items[2].count == 2,
            items and #items)
        check("[1] ...and the split flag on neither (whole stacks)",
            items and items[1].split == false and items[2].split == false)

        -- The window: the row keeps its AH section, the summary and the Fill
        -- button name the bank alt. QM-017 groups the two bag stacks into ONE
        -- drawn row, so the counts here are drawn rows (the delivery below is
        -- still both stacks).
        instrument()
        local okOpen, errOpen = pcall(ns.Main.Toggle, ns.Main)
        check("[1] the window builds and draws", okOpen, errOpen)
        local info = ns.Main.LayoutInfo()
        -- QM-091: one section, not two. The routed row is filed under the bank
        -- alt's Mail header (count 1, chip = the ACTION mail), the Auction house
        -- header is gone, and the row is still counted as an auction row.
        local ahSection = sectionFor(ns, "auction")
        local mailSection = sectionFor(ns, "mail:" .. BANK)
        check("[1] the AH row rides the bank alt's Mail section; no Auction house header",
            ahSection == nil and mailSection ~= nil
            and mailSection.label == "Mail to " .. BANK and mailSection.count == 1
            and mailSection.verdict == "mail" and mailSection.mixedAuction == 1,
            mailSection and (tostring(mailSection.label) .. "/" .. tostring(mailSection.count)
                .. "/" .. tostring(mailSection.verdict) .. "/" .. tostring(mailSection.mixedAuction))
            or ("auction=" .. tostring(ahSection)))
        check("[1] /fac debug proves the merged row is still an auction row",
            has(ns.Debug.Build(), "auctionInMail=1"), (ns.Debug.Build():match("auctionInMail=%d") or "none"))
        check("[1] the whole list is keep, then the bank alt's Mail -- one pile",
            sectionKeys(ns) == "keep=1 mail:" .. BANK .. "=1", sectionKeys(ns))
        check("[1] the summary counts the AH pile in its mail line",
            info and has(info.summary, "mail 1 (" .. BANK .. " 1)"), info and info.summary)
        check("[1] ...and still counts the AH section itself",
            info and has(info.summary, "AH 1"), info and info.summary)
        local btn = fillButton(created)
        check("[1] the Fill button states the count, the note names the bank alt",
            btn and textOf(btn.label) == "FILL " .. DOT .. " 1"
            and info and info.footNote == "to " .. BANK .. " " .. DOT .. " 1 item",
            (btn and textOf(btn.label) or "?") .. " / " .. tostring(info and info.footNote))
        check("[1] ...and carries the bank alt as its target",
            btn and btn.__to == BANK and btn.__count == 1,
            btn and (tostring(btn.__to) .. "/" .. tostring(btn.__count)))

        -- ============================================================== 2
        -- The player path: press the button, read what reaches Mail:Fill.
        local captured, called = nil, 0
        ns.Mail.Fill = function(self, delivery) captured = delivery; called = called + 1; return true end
        ns.Gold.FillMailMoney = function() return nil, nil end
        local press = btn and btn.__scripts and btn.__scripts.OnClick
        check("[2] fixture: the Fill button has a click handler", press ~= nil)
        if press then pcall(press, btn) end
        check("[2] pressing Fill calls Mail:Fill once", called == 1, called)
        check("[2] ...for the bank alt", captured and captured.to == BANK,
            captured and tostring(captured.to))
        check("[2] ...with the AH stacks attached", captured and captured.items and #captured.items == 2,
            captured and captured.items and #captured.items)
        check("[2] ...in bag order with their own counts",
            captured and captured.items[1].count == 1 and captured.items[2].count == 2)
    end

    -- ================================================================== 3
    -- ON the bank alt: never a self-mail. The AH pile stays where it is.
    reset()
    do
        local chat = {}
        buildWorld({ me = BANK, slots = {
            [1] = { id = AH_ITEM, count = 1 },
            [2] = { id = AH_ITEM, count = 2 },
        } }, chat)
        local ns = loadFresh(files)
        ns.Alts:Set("bank", BANK)

        local okV, verdicts = pcall(ns.Judge.Verdicts, ns.Judge)
        check("[3] judging does not throw", okV == true, tostring(verdicts))
        local ah = rowsFor(okV and verdicts or {}, AH_ITEM)
        check("[3] the bank alt keeps its AH stacks local (verdict unchanged)",
            ah[1] and ah[1].verdict == "auction", ah[1] and ah[1].verdict)
        check("[3] ...with NO destination", ah[1] and ah[1].to == nil,
            ah[1] and tostring(ah[1].to))
        check("[3] ...and no '-> bank alt' on the reason",
            ah[1] and not has(ah[1].reason, "-> bank alt"), ah[1] and ah[1].reason)
        check("[3] nothing is queued for delivery",
            ns.Judge:FirstDeliveryFrom(verdicts) == nil,
            tostring(ns.Judge:FirstDeliveryFrom(verdicts)))

        instrument()
        ns.Main:Toggle()
        local info = ns.Main.LayoutInfo()
        -- QM-091: on the bank alt the AH pile keeps its own section -- there is
        -- nowhere to mail it, and no Mail-to-self is invented.
        local ahSection = sectionFor(ns, "auction")
        check("[3] the bank alt keeps a real Auction house section with its grouped row",
            ahSection ~= nil and ahSection.label == "Auction house" and ahSection.count == 1
            and ahSection.verdict == "auction" and ahSection.mixedAuction == 1,
            ahSection and (tostring(ahSection.label) .. "/" .. tostring(ahSection.count)
                .. "/" .. tostring(ahSection.mixedAuction)))
        check("[3] ...and no Mail section to itself exists",
            sectionFor(ns, "mail:" .. BANK) == nil and sectionKeys(ns) == "auction=1",
            sectionKeys(ns))
        check("[3] /fac debug counts no routed rows on the bank alt",
            has(ns.Debug.Build(), "auctionInMail=0"), (ns.Debug.Build():match("auctionInMail=%d") or "none"))
        check("[3] the summary has no mail pile", info and has(info.summary, "mail 0"),
            info and info.summary)
        local btn = fillButton(created)
        check("[3] the Fill button has nothing to state (disabled)",
            btn and textOf(btn.label) == "FILL MAIL" and btn:IsEnabled() == false,
            btn and textOf(btn.label))
        check("[3] ...and no target", btn and btn.__to == nil, btn and tostring(btn.__to))

        -- The player path: pressing it must mail NOTHING (the self-mail guard).
        local called = 0
        ns.Mail.Fill = function() called = called + 1; return true end
        local press = btn and btn.__scripts and btn.__scripts.OnClick
        if press then pcall(press, btn) end
        check("[3] pressing Fill mails nothing", called == 0, called)
        local said = 0
        for _, line in ipairs(chat) do
            if has(line, "Nothing to mail right now") then said = said + 1 end
        end
        check("[3] ...and says so in chat", said == 1, table.concat(chat, " / "))
    end

    -- ================================================================== 4
    -- No bank alt set: local, and the row says why it stays.
    reset()
    do
        local chat = {}
        buildWorld({ me = ME, slots = { [1] = { id = AH_ITEM, count = 1 } } }, chat)
        local ns = loadFresh(files)
        check("[4] fixture: no bank alt", ns.Alts:Bank() == nil, tostring(ns.Alts:Bank()))

        local okV, verdicts = pcall(ns.Judge.Verdicts, ns.Judge)
        check("[4] judging does not throw", okV == true, tostring(verdicts))
        local ah = rowsFor(okV and verdicts or {}, AH_ITEM)
        check("[4] the row stays local", ah[1] and ah[1].verdict == "auction"
            and ah[1].to == nil, ah[1] and tostring(ah[1].to))
        check("[4] ...the value text is untouched", ah[1] and ah[1].reason:match("^AH ") ~= nil,
            ah[1] and ah[1].reason)
        check("[4] ...and the hint says exactly why",
            ah[1] and ah[1].deHint == "no bank alt set - AH items stay here",
            ah[1] and tostring(ah[1].deHint))
        check("[4] nothing is queued", ns.Judge:FirstDeliveryFrom(verdicts) == nil)

        instrument()
        ns.Main:Toggle()
        -- QM-091: nothing to route to -> the Auction house header stays, and no
        -- mail section is invented for a bank alt that is not set.
        local ahSection = sectionFor(ns, "auction")
        check("[4] no bank alt: the Auction house section is still drawn, alone",
            ahSection ~= nil and ahSection.label == "Auction house" and ahSection.count == 1
            and ahSection.verdict == "auction" and sectionKeys(ns) == "auction=1",
            sectionKeys(ns))
        local btn = fillButton(created)
        check("[4] the Fill button stays unnamed (disabled)",
            btn and textOf(btn.label) == "FILL MAIL" and btn:IsEnabled() == false,
            btn and textOf(btn.label))
    end

    -- ================================================================== 5
    -- A FLOOR on the same item still wins: the floor's allocation, not this rule.
    reset()
    do
        local chat = {}
        buildWorld({ me = ME, slots = {
            [1] = { id = AH_ITEM, count = 1 },
            [2] = { id = AH_ITEM, count = 2 },
        } }, chat)
        local ns = loadFresh(files)
        ns.Alts:Set("bank", BANK)
        ns.Judge:SetMinimum(AH_ITEM, 2)

        local okV, verdicts = pcall(ns.Judge.Verdicts, ns.Judge)
        check("[5] judging does not throw", okV == true, tostring(verdicts))
        local rows = okV and verdicts or {}
        local ah = rowsFor(rows, AH_ITEM)
        -- Positive control: the floor really rewrote the item.
        check("[5] the floor replaced the AH rows", #ah == 3, #ah)
        check("[5] no row is an auction row any more",
            #ah > 0 and ah[1].verdict ~= "auction", ah[1] and ah[1].verdict)
        local kept, sent = 0, nil
        for _, r in ipairs(ah) do
            if r.verdict == "keep" then kept = kept + 1 end
            if r.verdict == "mail" then sent = r end
        end
        check("[5] 2 units stay as two keep rows", kept == 2, kept)
        check("[5] the floor's surplus is one mail row to the bank alt",
            sent and sent.to == BANK and sent.sendCount == 1,
            sent and (tostring(sent.to) .. "/" .. tostring(sent.sendCount)))
        check("[5] ...with the floor's reason, not this rule's",
            sent and has(sent.reason, "Everyone needs 2") and not has(sent.reason, "-> bank alt"),
            sent and sent.reason)
        local to, items = ns.Judge:FirstDeliveryFrom(rows)
        check("[5] the delivery is the floor's split, not the whole stack",
            to == BANK and items and #items == 1 and items[1].count == 1
            and items[1].split == true, tostring(to) .. "/" .. tostring(items and #items))
    end

    -- ================================================================== 6
    -- A player override TO auction is still an AH item.
    reset()
    do
        local chat = {}
        buildWorld({ me = ME, slots = {
            [1] = { id = AH_ITEM, count = 1 },
            [2] = { id = BOUND_ITEM, count = 1, bound = true },
            [3] = { id = QUEST_ITEM, count = 1 },
        } }, chat)
        local ns = loadFresh(files)
        ns.Alts:Set("bank", BANK)

        local okSet = ns.Judge:SetOverride(AH_ITEM, "auction")
        check("[6] fixture: the override took", okSet == true)
        local verdict, reason, to = ns.Judge:Verdict({ itemID = AH_ITEM, classID = 15,
            subclassID = 0, equipLoc = "", iLvl = 1, quality = 1, count = 4, sellPrice = 5 })
        check("[6] an override to auction routes to the bank alt", verdict == "auction" and to == BANK,
            tostring(verdict) .. "/" .. tostring(to))
        check("[6] ...saying it was the player's call and where it goes",
            has(reason, "You set this") and reason:sub(-11) == "-> bank alt", reason)

        -- The 0.20.0 regressions: soulbound and quest rows never ride the mail.
        -- QM-102: BOUND_ITEM answers bindType 1 (the stub's `d.bound and 1`), so
        -- its word is the client's own BoP, not Soulbound.
        local rows = ns.Judge:Verdicts()
        local boundRow = rowsFor(rows, BOUND_ITEM)[1]
        check("[7] a bound (BoP) row is untouched (keep, no destination)",
            boundRow and boundRow.verdict == "keep" and boundRow.reason == "BoP"
            and boundRow.to == nil,
            boundRow and (tostring(boundRow.verdict) .. "/" .. tostring(boundRow.to)))
        local questRow = rowsFor(rows, QUEST_ITEM)[1]
        check("[7] a quest row is untouched (keep, no destination)",
            questRow and questRow.verdict == "keep" and questRow.reason == "Quest item"
            and questRow.to == nil,
            questRow and (tostring(questRow.verdict) .. "/" .. tostring(questRow.to)))
        check("[7] neither is a delivery",
            ns.Judge:FirstDeliveryFrom({ boundRow, questRow }) == nil)

        -- ON the bank alt the same override stays local (never a self-mail).
        reset()
        local chat2 = {}
        buildWorld({ me = BANK, slots = { [1] = { id = AH_ITEM, count = 1 } } }, chat2)
        local ns2 = loadFresh(files)
        ns2.Alts:Set("bank", BANK)
        ns2.Judge:SetOverride(AH_ITEM, "auction")
        local v2, r2, t2 = ns2.Judge:Verdict({ itemID = AH_ITEM, classID = 15,
            subclassID = 0, equipLoc = "", iLvl = 1, quality = 1, count = 1, sellPrice = 5 })
        check("[6] the same override on the bank alt stays local",
            v2 == "auction" and t2 == nil and not has(r2, "-> bank alt"),
            tostring(v2) .. "/" .. tostring(t2))
    end

    out(("qm029: %d PASS, %d FAIL"):format(passes, failures))
end

RUN = run
