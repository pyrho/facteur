-- qm016.lua -- QM-016 evidence: a soulbound non-upgrade is vendor trash,
-- quest items are never in the window (QM-034: the Settings switch is gone;
-- the row stays in /fac debug as state truth), and the
-- disenchant number is a HINT on the row -- QM-023 removed the old
-- mail-to-the-enchanter route, so a DE value never picks a destination.
--
--   node run.js <addonDir> harness.lua qm016.lua
--
-- What it proves:
--   [1] Soulbound + equippable: higher ilvl -> keep [Upgrade: iLvl N vs M
--       worn, QM-054]; equal,
--       lower -> vendor with the coin; empty slot -> keep; a worn item whose
--       own data is not cached -> keep (never destroy what could not be
--       compared); a bound non-equippable keeps the old Soulbound verdict.
--   [2] Quest items are never in the window: no section, no count, no summary
--       number, no drawn row, and a stale saved key does not bring them back.
--       /fac debug still prints them. [2b] the mail piles and /fac mail exclude
--       them too, and [2c] a stale saved override cannot resurrect the row.
--   [3] Disenchant above both the vendor and the AH net -> the ordinary sell
--       verdict, with "DE ~X" as the row hint (QM-023: never a mail).
--   [4] No enchanter role set -> the same verdict and the same hint.
--   [5] The enchanter role is not an input at all: bound -> vendor, unbound
--       -> auction, whoever fills the enchanting box.
--   [6] Disenchant Buddy absent -> nothing changes, and no ns.Call counter
--       moves (the module degrades without asking the client anything).
--   [7] DE.Parse reads the addon's real line format (icon coins, both quantity
--       forms) and refuses lines with no price.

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

-- --------------------------------------------------------------- item worlds

local TUNIC = 20001        -- green leather chest, iLvl 30
local TUNIC_BIG = 20002    -- green leather chest, iLvl 50
local WORN = 20010         -- the gold chest worn by the player
local WAND = 20003         -- bound blue wand, not equippable? (see below)
local QUESTITEM = 20004    -- a quest item
local TRINKET = 20005      -- a bound non-equippable curiosity

local function link(id) return ("|cff1eff00|Hitem:%d::::::::::|h[item %d]|h|r"):format(id, id) end

local INFO = {
    [TUNIC]      = { name = "Honed Leather Tunic", quality = 2, iLvl = 30, classID = 4,
                     subclassID = 2, equipLoc = "INVTYPE_CHEST", sell = 100,
                     class = "Armor", subclass = "Leather" },
    [TUNIC_BIG]  = { name = "Honed Leather Vest", quality = 2, iLvl = 50, classID = 4,
                     subclassID = 2, equipLoc = "INVTYPE_CHEST", sell = 100,
                     class = "Armor", subclass = "Leather" },
    [WORN]       = { name = "Worn Gold Chest", quality = 3, iLvl = 40, classID = 4,
                     subclassID = 2, equipLoc = "INVTYPE_CHEST", sell = 500,
                     class = "Armor", subclass = "Leather" },
    [QUESTITEM]  = { name = "Grime-Encrusted Ring", quality = 1, iLvl = 1, classID = 12,
                     subclassID = 0, equipLoc = "", sell = 0,
                     class = "Quest", subclass = "Quest" },
    -- Trade Goods: a bound stack of cloth has nothing to equip, so nothing to
    -- compare it against.
    [TRINKET]    = { name = "Bound Linen Cloth", quality = 1, iLvl = 1, classID = 7,
                     subclassID = 5, equipLoc = "", sell = 4,
                     class = "Trade Goods", subclass = "Cloth" },
}

--- A bag world: `slots` is { [slotIndex] = { id = n, count = n, bound = bool } }.
--- `opts.worn` is the item id equipped in every slot (nil = empty slots),
--- `opts.items` overrides/extends the item table.
local function buildWorld(slots, opts)
    opts = opts or {}
    local info = opts.items or INFO
    local bags = { [0] = { size = 12, slots = slots or {} }, [1] = { size = 4, slots = {} } }
    local worn = opts.worn

    override("GetTime", function() return 1000 end)
    override("InCombatLockdown", function() return false end)
    override("UnitClass", function() return "Paladin", "PALADIN" end)
    override("UnitName", function() return "Brinwen", "" end)
    -- The auction-house key CraftersJournal files a scan under; both calls are
    -- on the real client, so a world without them would count phantom misses.
    override("UnitFactionGroup", function() return "Alliance", "Alliance" end)
    override("C_GameRules", { GetCurrentGameModeRecordID = function() return 1 end })
    override("C_Timer", { After = function() end })
    override("print", function() end)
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
            local slot = bags[b] and bags[b].slots[s]
            return slot and link(slot.id) or nil
        end,
        GetContainerItemInfo = function(b, s)
            local slot = bags[b] and bags[b].slots[s]
            if not slot then return nil end
            return { itemID = slot.id, stackCount = slot.count, quality = 1,
                isBound = slot.bound == true, isLocked = false, hyperlink = link(slot.id) }
        end,
    })
    override("C_Item.GetItemInfo", function(id)
        local d = info[id]
        if not d then return nil end
        return d.name, link(id), d.quality, d.iLvl, d.reqLevel or 1, d.class,
            d.subclass, 20, d.equipLoc or "", "icon", d.sell or 0, d.classID,
            d.subclassID, d.bound and 1 or 0
    end)
    override("C_Item.GetItemInfoInstant", function(id)
        local d = info[id]
        if not d then return nil end
        return id, d.class, d.subclass, d.equipLoc or "", "icon", d.classID, d.subclassID
    end)
    override("GetInventorySlotInfo", function(name) return 5, name end)
    override("GetInventoryItemLink", function(_, slot)
        if type(worn) == "table" then
            local id = worn[slot]
            return id and link(id) or nil
        end
        return worn and link(worn) or nil
    end)
    return bags
end

--- The auction house price CraftersJournal would have left behind: one listing
--- of `unit` copper for `id`.
local function plantAH(id, unit)
    override("CraftersJournalDB", { track = {
        ["gm1-Alliance"] = { time = 1000, packed = (";%d:1:%d:sig="):format(id, unit) },
    } })
end

--- Stand-in for Disenchant Buddy being loaded: its own load-time global.
local function plantDisenchantBuddy(profile)
    override("DisenchantBuddy_Profile", profile or {})
end

--- Run fn and report whether it moved the ns.Call counters at all.
local function quietRun(ns, fn)
    local before = ns.CallStats()
    local e0, m0 = before.errors, before.missing
    local names0 = {}
    for name, n in pairs(before.missingNames or {}) do names0[name] = n end
    local ok, err = pcall(fn)
    local after = ns.CallStats()
    local dE, dM = after.errors - e0, after.missing - m0
    local grew = {}
    for name, n in pairs(after.missingNames or {}) do
        if (names0[name] or 0) ~= n then grew[#grew + 1] = name end
    end
    return dE == 0 and dM == 0 and ok,
        ("%+d errors %+d misses%s%s"):format(dE, dM,
            #grew > 0 and (" [" .. table.concat(grew, ", ") .. "]") or "",
            ok and "" or (" (threw: " .. tostring(err) .. ")"))
end

local function rowFor(rows, id)
    for _, row in ipairs(rows or {}) do
        if type(row.entry) == "table" and row.entry.itemID == id then return row end
    end
end

-- ------------------------------------------------------------------- cases

local function run(files)
    -- ================================================================== 1
    -- Soulbound: vendor unless it upgrades what is worn.
    reset()
    do
        plantDisenchantBuddy()
        buildWorld({ [1] = { id = TUNIC, count = 1, bound = true } }, { worn = WORN })
        local ns = loadFresh(files)

        -- worn 40, carried 30 -> not an upgrade -> vendor
        local row = ns.Judge:Verdict({ itemID = TUNIC, classID = 4, subclassID = 2,
            equipLoc = "INVTYPE_CHEST", iLvl = 30, quality = 2, count = 1, bound = true,
            sellPrice = 100 })
        check("[1] a soulbound item below what is worn is vendored", row == "vendor", row)

        -- equal ilvl -> not an upgrade either
        local equal = ns.Judge:Verdict({ itemID = TUNIC, classID = 4, subclassID = 2,
            equipLoc = "INVTYPE_CHEST", iLvl = 40, quality = 2, count = 1, bound = true,
            sellPrice = 100 })
        check("[1] equal ilvl is not an upgrade", equal == "vendor", equal)

        -- carried 50 over worn 40 -> upgrade
        local up = ns.Judge:Verdict({ itemID = TUNIC_BIG, classID = 4, subclassID = 2,
            equipLoc = "INVTYPE_CHEST", iLvl = 50, quality = 2, count = 1, bound = true,
            sellPrice = 100 })
        check("[1] a soulbound upgrade stays", up == "keep", up)
        local _, reason = ns.Judge:Verdict({ itemID = TUNIC_BIG, classID = 4, subclassID = 2,
            equipLoc = "INVTYPE_CHEST", iLvl = 50, quality = 2, count = 1, bound = true,
            sellPrice = 100 })
        -- QM-054 D3: the keep reason carries the comparison, never a bare
        -- "Upgrade for you" with no number behind it.
        check("[1] ...with the upgrade reason and its numbers",
            reason == "Upgrade: iLvl 50 vs 40 worn", reason)

        -- the reason on the vendor row names the coin
        local _, vendorReason = ns.Judge:Verdict({ itemID = TUNIC, classID = 4,
            subclassID = 2, equipLoc = "INVTYPE_CHEST", iLvl = 30, quality = 2,
            count = 1, bound = true, sellPrice = 100 })
        check("[1] the vendor reason shows what it pays", has(vendorReason, "Vendor"),
            vendorReason)

        -- empty slot: anything beats nothing
        _G.GetInventoryItemLink = function() return nil end
        local empty = ns.Judge:Verdict({ itemID = TUNIC, classID = 4, subclassID = 2,
            equipLoc = "INVTYPE_CHEST", iLvl = 30, quality = 2, count = 1, bound = true,
            sellPrice = 100 })
        check("[1] an empty slot makes it an upgrade", empty == "keep", empty)

        -- worn item not cached yet -> Upgrade answers nil -> keep, never destroy
        _G.GetInventoryItemLink = function() return link(WORN) end
        _G.C_Item.GetItemInfo = function(id)
            if id == WORN then return nil end
            local d = INFO[id]
            if not d then return nil end
            return d.name, link(id), d.quality, d.iLvl, 1, d.class, d.subclass, 20,
                d.equipLoc or "", "icon", d.sell or 0, d.classID, d.subclassID, 0
        end
        local unknown = ns.Judge:Verdict({ itemID = TUNIC, classID = 4, subclassID = 2,
            equipLoc = "INVTYPE_CHEST", iLvl = 30, quality = 2, count = 1, bound = true,
            sellPrice = 100 })
        check("[1] an uncached worn item keeps it, never vendors it", unknown == "keep",
            unknown)

        -- bound, nothing to equip -> the old verdict, untouched
        local cloth = ns.Judge:Verdict({ itemID = TRINKET, classID = 7, subclassID = 5,
            equipLoc = "", iLvl = 1, quality = 1, count = 5, bound = true, sellPrice = 4 })
        check("[1] a bound non-equippable item keeps the Soulbound verdict",
            cloth == "keep", cloth)
    end

    -- ================================================================== 2
    -- QM-034: quest items are never in the window, in no count and in no mail
    -- pile -- the Settings switch is gone and a stale saved key changes
    -- nothing. /fac debug keeps them (Judge is untouched).
    reset()
    do
        plantDisenchantBuddy()
        plantAH(TUNIC, 5000)
        buildWorld({
            [1] = { id = QUESTITEM, count = 1 },
            [2] = { id = TUNIC, count = 1 },
            [3] = { id = TUNIC, count = 1, bound = true },
        }, { worn = WORN })
        local ns = loadFresh(files)

        local rows = ns.Judge:Verdicts()
        local questRow = rowFor(rows, QUESTITEM)
        check("[2] the quest row is still judged (state truth)",
            questRow and questRow.verdict == "keep" and questRow.reason == "Quest item",
            questRow and questRow.verdict)
        check("[2] ...and is flagged for the window", questRow and questRow.questItem == true,
            questRow and tostring(questRow.questItem))

        ns.Main:Toggle()
        OpenEverySection(ns)        -- QM-088: the window opens folded except LOOK
        local layout = ns.Main.LayoutInfo()
        check("[2] the summary counts only the two real items",
            layout and has(layout.summary, "2 items"), layout and layout.summary)
        check("[2] no keep pile from the quest item", layout and layout.summary
            and has(layout.summary, "keep 0"), layout and layout.summary)
        local questSection = false
        for _, s in ipairs((layout and layout.sections) or {}) do
            if s.key == "keep" and s.count > 0 then questSection = true end
        end
        check("[2] the keep section does not carry the quest row", not questSection)
        check("[2] the visible rows are the two real items", layout and layout.rowsShown == 2,
            layout and layout.rowsShown)

        -- Not drawn at all: no row widget carries the quest entry (the scroll
        -- content is walked for the real entries as the positive control).
        local drawn, questDrawn, realDrawn = 0, false, false
        local function walkRows(w, depth)
            if not w or depth > 4 then return end
            for _, kid in ipairs(rawget(w, "__children") or {}) do
                local e = rawget(kid, "__entry")
                if type(e) == "table" and e.itemID then
                    drawn = drawn + 1
                    if e.itemID == QUESTITEM then questDrawn = true end
                    if e.itemID == TUNIC then realDrawn = true end
                end
                walkRows(kid, depth + 1)
            end
        end
        walkRows(_G.FacteurScrollContent, 0)
        check("[2] the window draws the two real rows (positive control)",
            realDrawn and drawn == 2, drawn)
        check("[2] ...and the quest row is not drawn at all", questDrawn == false,
            "a widget carries the quest entry")

        local dump = ns.Debug.Build()
        check("[2] /fac debug still prints the quest item",
            has(dump, "Grime-Encrusted Ring") and has(dump, "[Quest item]"),
            "no quest row in the dump")

        -- The Settings switch no longer exists, in any wording.
        local settings = ns.Settings:Build()
        local function texts(w, bag, depth)
            bag, depth = bag or {}, depth or 0
            if depth > 6 then return bag end
            for _, kid in ipairs(rawget(w, "__children") or {}) do
                local t = kid.GetText and kid:GetText()
                if type(t) == "string" and t ~= "" then bag[#bag + 1] = { widget = kid, text = t } end
                texts(kid, bag, depth + 1)
            end
            return bag
        end
        local questText, clearText, debugText
        for _, entry in ipairs(texts(settings)) do
            -- case-insensitive on purpose: a control worded "Quest", "quest
            -- items" or "QUEST" all count as the thing the player asked to lose.
            if type(entry.text) == "string" and entry.text:lower():find("quest", 1, true) then
                questText = entry.text
            end
            if has(entry.text, "Clear classifications") then clearText = true end
            if has(entry.text, "Copy debug") then debugText = true end
        end
        check("[2] no settings control mentions quest items", questText == nil, questText)
        check("[2] positive control: the page still draws its own buttons",
            clearText == true and debugText == true)

        -- A save from an older version still carries the key. The read is gone,
        -- so writing it by hand brings nothing back.
        ns.db.showQuestItems = true
        local okRefresh = pcall(ns.Main.Refresh)
        local back = ns.Main.LayoutInfo()
        check("[2] a hand-written quest-items key brings no quest row back",
            okRefresh and back and back.rowsShown == 2 and has(back.summary, "2 items")
            and not has(back.summary, "3 items"),
            back and back.summary)
    end

    -- ================================================================ 2b
    -- The mail piles and /fac mail read the same filtered list: the quest item
    -- adds no pile entry and no Fill line.
    reset()
    do
        plantDisenchantBuddy()
        buildWorld({
            [1] = { id = QUESTITEM, count = 1 },
            [2] = { id = TRINKET, count = 3 },     -- cloth the player classified as mail
        }, { worn = WORN })
        local ns = loadFresh(files)
        ns.Judge:SetOverride(TRINKET, "mail", "Coppergate")

        ns.Main:Toggle()
        OpenEverySection(ns)        -- QM-088: the window opens folded except LOOK
        local layout = ns.Main.LayoutInfo()
        check("[2b] the summary counts one item and one mail row",
            layout and has(layout.summary, "1 item")
            and has(layout.summary, "mail 1 (Coppergate 1)"), layout and layout.summary)
        check("[2b] the Fill button carries that one pile",
            layout and layout.mailButton == "FILL " .. DOT .. " 1",
            layout and tostring(layout.mailButton))

        local captured, called = nil, 0
        ns.Mail.Fill = function(self, delivery) captured = delivery; called = called + 1; return true end
        ns.Gold.FillMailMoney = function() return nil, nil end
        local okFill, errFill = pcall(ns.Main.FillMail)
        check("[2b] /fac mail fills one delivery, without throwing", okFill and called == 1,
            okFill and called or errFill)
        check("[2b] ...to the one target, with the real item only",
            captured and captured.to == "Coppergate" and captured.items and #captured.items == 1
            and captured.items[1].itemID == TRINKET and captured.items[1].count == 3,
            captured and (tostring(captured.to) .. "/" .. tostring(captured.items and #captured.items)))
    end

    -- ================================================================ 2c
    -- A stale saved classification cannot resurrect a quest row: the filter
    -- reads the entry's own quest mark (and class 12) beside Judge's flag, so
    -- an old override turns the row into a mail row in Judge and STILL stays
    -- out of the window and out of the Fill.
    reset()
    do
        plantDisenchantBuddy()
        buildWorld({
            [1] = { id = QUESTITEM, count = 1 },
            [2] = { id = TRINKET, count = 3 },
        }, { worn = WORN })
        local ns = loadFresh(files)
        ns.Judge:SetOverride(QUESTITEM, "mail", "Coppergate")
        ns.Judge:SetOverride(TRINKET, "mail", "Coppergate")

        local rows = ns.Judge:Verdicts()
        local questRow = rowFor(rows, QUESTITEM)
        check("[2c] Judge follows the saved override (state truth unchanged)",
            questRow and questRow.verdict == "mail" and questRow.questItem == nil,
            questRow and tostring(questRow.verdict))

        ns.Main:Toggle()
        OpenEverySection(ns)        -- QM-088: the window opens folded except LOOK
        local layout = ns.Main.LayoutInfo()
        check("[2c] the window still hides the quest row", layout and layout.rowsShown == 1,
            layout and layout.rowsShown)
        check("[2c] ...no quest section and a one-item summary",
            layout and has(layout.summary, "1 item")
            and has(layout.summary, "mail 1 (Coppergate 1)"), layout and layout.summary)
        check("[2c] ...and one Fill pile, not two",
            layout and layout.mailButton == "FILL " .. DOT .. " 1",
            layout and tostring(layout.mailButton))

        local captured, called = nil, 0
        ns.Mail.Fill = function(self, delivery) captured = delivery; called = called + 1; return true end
        ns.Gold.FillMailMoney = function() return nil, nil end
        local okFill, errFill = pcall(ns.Main.FillMail)
        check("[2c] /fac mail sends the real item only",
            okFill and called == 1 and captured and captured.items and #captured.items == 1
            and captured.items[1].itemID == TRINKET,
            okFill and (captured and #(captured.items or {}) or errFill))
    end

    -- ================================================================== 3
    -- QM-023: DE above both the vendor and the AH is a HINT, never a route.
    reset()
    do
        plantDisenchantBuddy()
        plantAH(TUNIC, 5000)                    -- the AH nets 4750 for one
        buildWorld({ [1] = { id = TUNIC, count = 1 } }, { worn = WORN })
        local ns = loadFresh(files)
        -- QM-031: the enchanting role no longer exists (Alts:Set refuses it).
        -- A save from an older version still carries it; write it the way that
        -- save would and prove the number stays a HINT, never a route.
        ns.db.roles = ns.db.roles or {}
        ns.db.roles.enchanting = "Amelia Bankerson"

        -- 12345 DE vs 4750 AH net vs 100 vendor -> still the AH, with the number
        ns.DE.Ingest(2, 4, 30, 12345)
        local entry = { itemID = TUNIC, classID = 4, subclassID = 2,
            equipLoc = "INVTYPE_CHEST", iLvl = 30, quality = 2, count = 1, sellPrice = 100 }
        local verdict, reason, to, hint = ns.Judge:Verdict(entry)
        check("[3] DE above both does not mail the item: the AH verdict stands",
            verdict == "auction", verdict)
        check("[3] ...nothing is mailed anywhere", to == nil, tostring(to))
        check("[3] ...the DE number rides the row as a hint", hint == "DE ~1g 23s",
            tostring(hint))

        -- 2000 is above the vendor but below the AH net: the AH wins, no hint.
        ns.DE.Ingest(2, 4, 30, 2000)
        local v2, r2, _, h2 = ns.Judge:Verdict(entry)
        check("[3] DE below the AH net leaves the AH verdict", v2 == "auction", v2)
        -- QM-029: with no bank alt set the empty hint slot says so; the DE
        -- number still never comes back when the AH nets more.
        check("[3] ...and no DE hint claims otherwise (the bank-alt note takes the empty slot)",
            not has(tostring(r2), "DE ~") and h2 == "no bank alt set - AH items stay here",
            tostring(r2) .. "/" .. tostring(h2))

        -- no AH price at all: DE above the vendor still routes nowhere -- the
        -- vendor verdict stands with the number as a hint.
        _G.CraftersJournalDB = nil
        ns.DE.Ingest(2, 4, 30, 500)
        local v3, _, to3, h3 = ns.Judge:Verdict(entry)
        check("[3] with no AH price DE above the vendor routes nothing either",
            v3 == "vendor" and to3 == nil, v3 .. "/" .. tostring(to3))
        check("[3] ...the vendor verdict carries the number as a hint", h3 == "DE ~5s 0c",
            tostring(h3))
        ns.DE.Ingest(2, 4, 30, 50)
        local v4, _, _, h4 = ns.Judge:Verdict(entry)
        check("[3] DE below the vendor is vendor, with no hint",
            v4 == "vendor" and h4 == nil, v4 .. "/" .. tostring(h4))
    end

    -- ================================================================== 4
    -- No enchanter role at all: the same verdict, the same hint.
    reset()
    do
        plantDisenchantBuddy()
        plantAH(TUNIC, 5000)
        buildWorld({ [1] = { id = TUNIC, count = 1 } }, { worn = WORN })
        local ns = loadFresh(files)
        ns.DE.Ingest(2, 4, 30, 12345)

        local entry = { itemID = TUNIC, classID = 4, subclassID = 2,
            equipLoc = "INVTYPE_CHEST", iLvl = 30, quality = 2, count = 1, sellPrice = 100 }
        local verdict, _, _, hint = ns.Judge:Verdict(entry)
        check("[4] no enchanter role -> the ordinary verdict", verdict == "auction", verdict)
        check("[4] ...with the DE number as a hint", hint == "DE ~1g 23s", hint)

        local rows = ns.Judge:Verdicts()
        check("[4] the row carries the hint", rows[1] and rows[1].deHint == hint,
            rows[1] and rows[1].deHint)
        check("[4] the verdict itself is untouched", rows[1] and rows[1].verdict == "auction",
            rows[1] and rows[1].verdict)
        local dump = ns.Debug.Build()
        check("[4] /fac debug prints the hint after the reason",
            has(dump, "DE ~1g 23s"), "no hint in the dump")
    end

    -- ================================================================== 5
    -- QM-023: the enchanter role is not a verdict input any more. Whoever
    -- fills the box, a bound item is vendored (hint on the row) and an unbound
    -- one is sold -- never a mail to the enchanter.
    reset()
    do
        plantDisenchantBuddy()
        plantAH(TUNIC, 5000)
        buildWorld({
            [1] = { id = TUNIC, count = 1, bound = true },
            [2] = { id = TUNIC, count = 1 },
        }, { worn = WORN })
        local ns = loadFresh(files)
        ns.db.roles = ns.db.roles or {}
        ns.db.roles.enchanting = "Brinwen"     -- the player (a stale save entry)
        ns.DE.Ingest(2, 4, 30, 12345)

        local bound = { itemID = TUNIC, classID = 4, subclassID = 2,
            equipLoc = "INVTYPE_CHEST", iLvl = 30, quality = 2, count = 1, bound = true,
            sellPrice = 100 }
        local bv, _, bto, bhint = ns.Judge:Verdict(bound)
        check("[5] a bound item is vendored, never kept for disenchanting here",
            bv == "vendor", bv)
        check("[5] ...and never mailed anywhere", bto == nil, tostring(bto))
        check("[5] ...the number is a hint on the row", bhint == "DE ~1g 23s", tostring(bhint))

        local free = { itemID = TUNIC, classID = 4, subclassID = 2,
            equipLoc = "INVTYPE_CHEST", iLvl = 30, quality = 2, count = 1, sellPrice = 100 }
        local fv, _, fto, fhint = ns.Judge:Verdict(free)
        check("[5] an unbound one is sold on the AH, not mailed", fv == "auction" and fto == nil,
            fv .. "/" .. tostring(fto))
        check("[5] ...with the number as a hint", fhint == "DE ~1g 23s", tostring(fhint))

        -- The save says someone else: every answer is identical.
        ns.db.roles = ns.db.roles or {}
        ns.db.roles.enchanting = "Amelia Bankerson"
        local bv2, _, bto2, bhint2 = ns.Judge:Verdict(bound)
        check("[5] a configured enchanter changes nothing: the same vendor verdict",
            bv2 == "vendor" and bto2 == nil and bhint2 == "DE ~1g 23s",
            bv2 .. "/" .. tostring(bto2) .. "/" .. tostring(bhint2))
    end

    -- ================================================================== 6
    -- Disenchant Buddy absent: nothing changes and nothing is asked.
    reset()
    do
        plantAH(TUNIC, 5000)
        buildWorld({ [1] = { id = TUNIC, count = 1 }, [2] = { id = TUNIC, count = 1, bound = true } },
            { worn = WORN })
        local ns = loadFresh(files)
        ns.db.roles = ns.db.roles or {}
        ns.db.roles.enchanting = "Amelia Bankerson"   -- stale save entry (role gone)

        check("[6] the module reports itself off", ns.DE.Status() == "off", ns.DE.Status())
        local quiet, detail = quietRun(ns, function() return ns.Judge:Verdicts() end)
        check("[6] judging moves no ns.Call counter", quiet, detail)
        local rows = ns.Judge:Verdicts()
        local hinted = 0
        -- QM-029: the no-bank-alt note is not a DE hint; count only the number.
        for _, row in ipairs(rows) do
            if type(row.deHint) == "string" and has(row.deHint, "DE ~") then hinted = hinted + 1 end
        end
        check("[6] no row carries a DE hint", hinted == 0, hinted)
        local unbound = rowFor(rows, TUNIC)
        check("[6] the unbound one is still the AH verdict",
            unbound and unbound.verdict == "auction", unbound and unbound.verdict)
        check("[6] /fac debug mail says de=off", has(ns.Debug.Build(), "de=off"), "no de= line")
    end

    -- ================================================================== 7
    -- The parser: Disenchant Buddy's own line format.
    reset()
    do
        plantDisenchantBuddy()
        buildWorld({}, { worn = WORN })
        local ns = loadFresh(files)
        local GOLD = "|TInterface\\MoneyFrame\\UI-GoldIcon:0:0:2:0|t"
        local SILVER = "|TInterface\\MoneyFrame\\UI-SilverIcon:0:0:2:0|t"
        local COPPER = "|TInterface\\MoneyFrame\\UI-CopperIcon:0:0:2:0|t"
        local dust = "  |TInterface\\Icons\\INV_Enchant_Dust_Small:0|t |cff1eff00Greater Magic Essence|r"
        local lines = {
            { left = "Honed Leather Tunic", right = "" },
            { left = "Disenchant results:", right = "" },
            { left = dust, right = "75% (1-2) x " .. GOLD .. " 12" },
            { left = dust, right = "75% (2) x " .. SILVER .. " 30" .. COPPER .. " 50" },
        }
        local copper, used = ns.DE.Parse(lines)
        check("[7] probabilities x quantities x coin icons add up", copper == 139575,
            tostring(copper))
        check("[7] ...and it counts the two priced lines", used == 2, tostring(used))

        local unpriced = { { left = dust, right = "75% (1-2) x" } }
        check("[7] a line with no price yields no value", ns.DE.Parse(unpriced) == nil,
            tostring(ns.DE.Parse(unpriced)))
        check("[7] an empty tooltip yields no value", ns.DE.Parse({}) == nil,
            tostring(ns.DE.Parse({})))

        -- bracket gating: white gear and trade goods are never probed
        check("[7] white gear has no disenchant bracket",
            ns.DE.Value({ quality = 1, classID = 4, iLvl = 10, count = 1 }) == nil)
        check("[7] trade goods have no disenchant bracket",
            ns.DE.Value({ quality = 2, classID = 7, iLvl = 10, count = 1 }) == nil)

        -- a modifier gate in Disenchant Buddy is reported, not guessed around
        _G.DisenchantBuddy_Profile = { Modifier = "SHIFT" }
        check("[7] a modifier gate turns the module off",
            has(ns.DE.Status(), "off"), ns.DE.Status())
        check("[7] ...and no value is offered", ns.DE.Value({ quality = 2, classID = 4,
            iLvl = 30, count = 1 }) == nil)
    end

    out(("\n%d passed, %d failed"):format(passes, failures))
    if failures > 0 then error("qm016 failures: " .. failures) end
end

_G.RUN = run
