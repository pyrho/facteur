-- qm016.lua -- QM-016 evidence: a soulbound non-upgrade is vendor trash, quest
-- items leave the window (one Settings switch brings them back), and a
-- disenchant number that beats the vendor and the auction house routes the item
-- to the enchanter.
--
--   node run.js <addonDir> harness.lua qm016.lua
--
-- What it proves:
--   [1] Soulbound + equippable: higher ilvl -> keep [Upgrade for you]; equal,
--       lower -> vendor with the coin; empty slot -> keep; a worn item whose
--       own data is not cached -> keep (never destroy what could not be
--       compared); a bound non-equippable keeps the old Soulbound verdict.
--   [2] Quest items are out of the window: no section, no count, no summary
--       number. /qm debug still prints them. The Settings switch flips it.
--   [3] Disenchant above both the vendor and the AH net -> mail to the
--       enchanter, reason "DE ~X (vendor Y)". Below either -> the ordinary
--       verdict stands.
--   [4] No enchanter role -> today's verdict plus the number as a hint, never
--       as a verdict.
--   [5] The enchanter IS this toon -> keep it here (a bound item cannot be
--       mailed; an unbound one need not be).
--   [6] Disenchant Buddy absent -> nothing changes, and no ns.Call counter
--       moves (the module degrades without asking the client anything).
--   [7] DE.Parse reads the addon's real line format (icon coins, both quantity
--       forms) and refuses lines with no price.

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
    for k in pairs(_G) do
        if not baseline[k] then _G[k] = nil end
    end
    _G.SlashCmdList = {}
    _G.UISpecialFrames = {}
    _G.QuartermasterDB = nil
end

local made = {}
local function loadFresh(files)
    made = {}
    local realCreate = _G.CreateFrame
    override("CreateFrame", function(...)
        local w = realCreate(...)
        made[#made + 1] = w
        return w
    end)
    local ns = {}
    for _, f in ipairs(files) do
        local chunk, err = load(f.code, "@" .. f.name)
        if not chunk then error("SYNTAX " .. f.name .. ": " .. tostring(err)) end
        local ok, e = pcall(chunk, "Quartermaster", ns)
        if not ok then error("LOAD FAILED " .. f.name .. ": " .. tostring(e)) end
    end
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
    override("GetItemInfo", function(id)
        local d = info[id]
        if not d then return nil end
        return d.name, link(id), d.quality, d.iLvl, d.reqLevel or 1, d.class,
            d.subclass, 20, d.equipLoc or "", "icon", d.sell or 0, d.classID,
            d.subclassID, d.bound and 1 or 0
    end)
    override("GetItemInfoInstant", function(id)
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
        check("[1] ...with the upgrade reason", reason == "Upgrade for you", reason)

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
        _G.GetItemInfo = function(id)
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
    -- Quest items leave the window; the dump keeps them; the switch flips it.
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

        local dump = ns.Debug.Build()
        check("[2] /qm debug still prints the quest item",
            has(dump, "Grime-Encrusted Ring") and has(dump, "Quest item"), "no quest row in the dump")

        -- the Settings switch is the one place that says otherwise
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
        local questBtn
        for _, entry in ipairs(texts(settings)) do
            if has(entry.text, "Quest items:") then questBtn = entry break end
        end
        check("[2] the settings page has the quest switch",
            questBtn and has(questBtn.text, "hidden"), questBtn and questBtn.text)
        if questBtn then
            local click = questBtn.widget.__scripts and questBtn.widget.__scripts.OnClick
            if click then pcall(click, questBtn.widget) end
            check("[2] flipping it turns quest items on", ns.db.showQuestItems == true,
                tostring(ns.db.showQuestItems))
            local shown = ns.Main.LayoutInfo()
            check("[2] ...and the summary counts them again", shown
                and has(shown.summary, "3 items"), shown and shown.summary)
            check("[2] ...with the keep pile back", shown and has(shown.summary, "keep 1"),
                shown and shown.summary)
        end
    end

    -- ================================================================== 3
    -- Disenchanting beats the vendor and the AH -> the enchanter.
    reset()
    do
        plantDisenchantBuddy()
        plantAH(TUNIC, 5000)                    -- the AH nets 4750 for one
        buildWorld({ [1] = { id = TUNIC, count = 1 } }, { worn = WORN })
        local ns = loadFresh(files)
        ns.Alts:Set("enchanting", "Amelia Bankerson")

        -- 12345 DE vs 4750 AH net vs 100 vendor -> the enchanter
        ns.DE.Ingest(2, 4, 30, 12345)
        local entry = { itemID = TUNIC, classID = 4, subclassID = 2,
            equipLoc = "INVTYPE_CHEST", iLvl = 30, quality = 2, count = 1, sellPrice = 100 }
        local verdict, reason, to = ns.Judge:Verdict(entry)
        check("[3] DE above both routes it to the enchanter", verdict == "mail", verdict)
        check("[3] ...to the enchanter role", to == "Amelia Bankerson", tostring(to))
        check("[3] ...and the reason compares the two numbers",
            reason == "DE ~1g 23s (vendor 1s 0c)", reason)

        -- 2000 is above the vendor but below the AH net: the AH wins.
        ns.DE.Ingest(2, 4, 30, 2000)
        local v2, r2 = ns.Judge:Verdict(entry)
        check("[3] DE below the AH net leaves the AH verdict", v2 == "auction", v2)
        check("[3] ...and no DE hint claims otherwise", not has(tostring(r2), "DE ~"), r2)

        -- no AH price at all: DE must only beat the vendor
        _G.CraftersJournalDB = nil
        ns.DE.Ingest(2, 4, 30, 500)
        local v3 = ns.Judge:Verdict(entry)
        check("[3] with no AH price DE above the vendor still routes", v3 == "mail", v3)
        ns.DE.Ingest(2, 4, 30, 50)
        local v4 = ns.Judge:Verdict(entry)
        check("[3] DE below the vendor is vendor", v4 == "vendor", v4)
    end

    -- ================================================================== 4
    -- No enchanter: today's verdict, plus the number as a hint.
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
        check("[4] no enchanter -> the ordinary verdict", verdict == "auction", verdict)
        check("[4] ...with the DE number as a hint", hint == "DE ~1g 23s (no enchanter set)", hint)

        local rows = ns.Judge:Verdicts()
        check("[4] the row carries the hint", rows[1] and rows[1].deHint == hint,
            rows[1] and rows[1].deHint)
        check("[4] the verdict itself is untouched", rows[1] and rows[1].verdict == "auction",
            rows[1] and rows[1].verdict)
        local dump = ns.Debug.Build()
        check("[4] /qm debug prints the hint after the reason",
            has(dump, "no enchanter set"), "no hint in the dump")
    end

    -- ================================================================== 5
    -- The enchanter is this toon: it stays, it does not get mailed.
    reset()
    do
        plantDisenchantBuddy()
        plantAH(TUNIC, 5000)
        buildWorld({
            [1] = { id = TUNIC, count = 1, bound = true },
            [2] = { id = TUNIC, count = 1 },
        }, { worn = WORN })
        local ns = loadFresh(files)
        ns.Alts:Set("enchanting", "Brinwen")     -- the player
        ns.DE.Ingest(2, 4, 30, 12345)

        -- bound: vendor trash with a DE number, and the enchanter is me
        local bound = ns.Judge:Verdict({ itemID = TUNIC, classID = 4, subclassID = 2,
            equipLoc = "INVTYPE_CHEST", iLvl = 30, quality = 2, count = 1, bound = true,
            sellPrice = 100 })
        check("[5] a bound item stays for disenchanting here", bound == "keep", bound)

        -- unbound: keep too, never a mail to yourself
        local free = ns.Judge:Verdict({ itemID = TUNIC, classID = 4, subclassID = 2,
            equipLoc = "INVTYPE_CHEST", iLvl = 30, quality = 2, count = 1, sellPrice = 100 })
        check("[5] an unbound one is kept here too", free == "keep", free)

        -- and the other way round: the enchanter is someone else, the item is
        -- bound, so no mailbox can carry it -- vendor, with the number as a hint
        ns.Alts:Set("enchanting", "Amelia Bankerson")
        local boundElsewhere = ns.Judge:Verdict({ itemID = TUNIC, classID = 4, subclassID = 2,
            equipLoc = "INVTYPE_CHEST", iLvl = 30, quality = 2, count = 1, bound = true,
            sellPrice = 100 })
        local _, _, _, boundHint = ns.Judge:Verdict({ itemID = TUNIC, classID = 4,
            subclassID = 2, equipLoc = "INVTYPE_CHEST", iLvl = 30, quality = 2, count = 1,
            bound = true, sellPrice = 100 })
        check("[5] a bound item cannot be mailed to another toon: vendor",
            boundElsewhere == "vendor", boundElsewhere)
        check("[5] ...and the row says why the number was not used",
            has(tostring(boundHint), "bound"), boundHint)
    end

    -- ================================================================== 6
    -- Disenchant Buddy absent: nothing changes and nothing is asked.
    reset()
    do
        plantAH(TUNIC, 5000)
        buildWorld({ [1] = { id = TUNIC, count = 1 }, [2] = { id = TUNIC, count = 1, bound = true } },
            { worn = WORN })
        local ns = loadFresh(files)
        ns.Alts:Set("enchanting", "Amelia Bankerson")

        check("[6] the module reports itself off", ns.DE.Status() == "off", ns.DE.Status())
        local quiet, detail = quietRun(ns, function() return ns.Judge:Verdicts() end)
        check("[6] judging moves no ns.Call counter", quiet, detail)
        local rows = ns.Judge:Verdicts()
        local hinted = 0
        for _, row in ipairs(rows) do if row.deHint then hinted = hinted + 1 end end
        check("[6] no row carries a DE hint", hinted == 0, hinted)
        local unbound = rowFor(rows, TUNIC)
        check("[6] the unbound one is still the AH verdict",
            unbound and unbound.verdict == "auction", unbound and unbound.verdict)
        check("[6] /qm debug mail says de=off", has(ns.Debug.Build(), "de=off"), "no de= line")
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
