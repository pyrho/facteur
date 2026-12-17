-- qm183.lua -- QM-183 evidence: the EQUIP category.
--
-- The player asked for "a new category like keep called EQUIP": an item that
-- belongs to one of his saved equipment sets must NEVER be handled -- no vendor
-- sell, no AH post, no mail fill, no floor/shortfall stock -- and it must stay
-- VISIBLE (silent exclusion is the ghost-debugging trap QM-068 guards against).
--
--   cd tools/harness && node run.js <addonDir> harness.lua qm183.lua
--
-- The client's API, from this build's own generated documentation
-- (Blizzard_APIDocumentationGenerated/EquipmentManagerDocumentation.lua):
--   C_EquipmentSet.GetEquipmentSetIDs()       -> { setID, ... }
--   C_EquipmentSet.GetEquipmentSetInfo(setID) -> name, icon, setId, isEquipped, ...
--   C_EquipmentSet.GetItemIDs(setID)          -> { itemID, ... } (nilable entries)
--   event: EQUIPMENT_SETS_CHANGED
-- The suite stubs exactly those three and NOTHING else, so a call shape the
-- client does not answer fails here.
--
-- Blocks:
--   [1] DETECTION: the snapshot is the client's, keyed by itemID -- every copy,
--       every stack; a set whose name the client will not answer still protects
--       its items; re-Refresh re-reads (a deleted set stops protecting).
--   [2] VERDICT: a set item answers `equip` with "In equipment set <name>" even
--       with a vendor price, an AH quote and a bank alt -- and a NON-set item of
--       the same shape keeps its old verdict (the control).
--   [3] BoP: the bound word comes first ("BoP - In equipment set ...",
--       "Soulbound - ..."), the VERDICT stays equip -- the bound ladder would
--       otherwise sell exactly the BoP set piece the player reported.
--   [4] OVERRIDES: Judge:SetOverride refuses with the gate sentence, and a
--       override planted BEFORE the item joined the set is inert.
--   [5] NOT HANDLED: DeliveryTo answers nil (Fill + AH staging), Vendor.Collect
--       and Panel.Collect refuse a stale vendor/auction row for a set item, and
--       the floor/cap pass counts it as a skip instead of mailing it.
--   [6] VISIBLE: the window draws an EQUIP section FIRST, with its label and
--       count, and the summary grows "equip N"; with no set items the section
--       and the token are both absent.
--   [6b] QM-256 rule 5: an EQUIP row and a conjured row draw NO chip (they are
--       floors, not routes) while the keep row beside them wears STAY -- and the
--       pooled widget that drew the equip row draws its chip again once it
--       carries a normal row.
--   [7] /fac debug: the `equip:` line reports api/sets/read/ids and the
--       `sections:` line carries the EQUIP count.
--   [8] EVENTS + FAIL-OPEN: EQUIPMENT_SETS_CHANGED re-reads the client (a set
--       edited mid-session protects the new item); with NO C_EquipmentSet at all
--       the feature is off and every verdict is exactly today's.
--   [9] the chip click on an EQUIP row refuses with the gate and writes nothing
--       (per-item escapes are a separate card).
--   QM-189 (the same category machinery, next verdict): BANK -- [10] the switch
--   and the override round-trip (to = nil, no second ledger, DeliveryTo and Fill
--   refuse it, bound/set refusals), [11] the chip: drawn/cyclable only while the
--   switch is on, its tag/colour/word/section label/summary, [12] the floor pass
--   and both panels leave a bank row alone, [13] /fac debug says off/on and
--   places a judged bank row.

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

-- QM-189: the drawn label / colour of a chip, read off the widget (never off a
-- table the draw also reads), so a colour pin measures what the player sees.
local function fsText(fs)
    if type(fs) ~= "table" then return "" end
    local ok, s = pcall(fs.GetText, fs)
    return ok and type(s) == "string" and s or ""
end

local function labelHex(chip)
    return fsText(type(chip) == "table" and chip.label or nil):match("|c(%x%x%x%x%x%x%x%x)")
end

local function rgbOf(hex)
    local r, g, b = tostring(hex):match("^%x%x(%x%x)(%x%x)(%x%x)$")
    return tonumber(r or "0", 16), tonumber(g or "0", 16), tonumber(b or "0", 16)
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

-- The items. SET_A / SET_B are in the set; PLAIN_A / PLAIN_B are shape-matched
-- controls (unbound gear with a vendor price / bound non-upgrade gear). All are
-- plate chests a WARRIOR can wear, so Judge's wear note never suffixes the
-- sentence under test.
local SET_A, SET_B, PLAIN_A, PLAIN_B, KEEP, CONJ = 60001, 60002, 60003, 60004, 60005, 60006
local ME = "Demetrius Ironvale"
local BANK = "Brigid"

local ITEMS = {
    [SET_A]   = { name = "Bulwark Chestguard", classID = 4, sub = 4, ilvl = 40, q = 3,
                  sell = 500, bind = 0, equip = "INVTYPE_CHEST" },
    [SET_B]   = { name = "Bulwark Helm", classID = 4, sub = 4, ilvl = 40, q = 3,
                  sell = 400, bind = 1, equip = "INVTYPE_HEAD" },
    [PLAIN_A] = { name = "Loose Chestguard", classID = 4, sub = 4, ilvl = 40, q = 3,
                  sell = 500, bind = 0, equip = "INVTYPE_CHEST" },
    [PLAIN_B] = { name = "Loose Helm", classID = 4, sub = 4, ilvl = 40, q = 3,
                  sell = 400, bind = 1, equip = "INVTYPE_HEAD" },
    -- a bound, worthless trinket: the ladder's own Keep row, here only so the
    -- section order has a keep pile to sit behind EQUIP.
    [KEEP]    = { name = "Cracked Orb", classID = 15, sub = 0, ilvl = 1, q = 1,
                  sell = 0, bind = 1 },
}

-- What the warrior is WEARING: better than every fixture (ilvl 60 vs 40), so
-- the controls land on the ladder's vendor step instead of "Upgrade".
local WORN = {
    INVTYPE_CHEST = 60100,
    INVTYPE_HEAD  = 60101,
}
-- The inventory slot NUMBERS the wear comparison asks about
-- (GetInventorySlotInfo answers `body, name`, and Judge passes the body on).
local SLOT_NUM = { INVTYPE_HEAD = 1, INVTYPE_CHEST = 5 }
ITEMS[60100] = { name = "Worn Chestguard", classID = 4, sub = 4, ilvl = 60, q = 3,
                 sell = 1, bind = 1, equip = "INVTYPE_CHEST" }
ITEMS[60101] = { name = "Worn Helm", classID = 4, sub = 4, ilvl = 60, q = 3,
                 sell = 1, bind = 1, equip = "INVTYPE_HEAD" }

local function link(id)
    local d = ITEMS[id]
    return ("|cff9d9d9d|Hitem:%d::::::::::|h[%s]|h|r"):format(id, d and d.name or "?")
end

-- The client's saved sets, mutable per block: this is the table the stub hands
-- to C_EquipmentSet, i.e. "the client owns the truth".
local SETS

local function installSets()
    override("C_EquipmentSet", {
        GetEquipmentSetIDs = function()
            local ids = {}
            for id in pairs(SETS) do ids[#ids + 1] = id end
            table.sort(ids)
            return ids
        end,
        GetEquipmentSetInfo = function(id)
            local s = SETS[id]
            if not s then return nil end
            return s.name, 0, id, false, #s.items, 0, 0, 0, 0
        end,
        GetItemIDs = function(id)
            local s = SETS[id]
            if not s then return nil end
            return s.items
        end,
    })
end

local function installBags(contents)
    override("C_Container", {
        GetContainerNumSlots = function(bag) return #(contents[bag] or {}) end,
        GetContainerNumFreeSlots = function(bag) return 0, 0 end,
        GetContainerItemLink = function(bag, slot)
            local id = (contents[bag] or {})[slot]
            return id and link(id) or nil
        end,
        GetContainerItemInfo = function(bag, slot)
            local id = (contents[bag] or {})[slot]
            if not id then return nil end
            local it = ITEMS[id]
            return { itemID = id, stackCount = it.stack or 1, quality = it.q,
                -- the container flag is its own fact: qm102 proved the flag and
                -- the client's bindType are different answers (a bound BoE has
                -- the flag and bindType 2).
                isBound = it.boundFlag == true or it.bind == 1,
                hasNoValue = it.sell == 0, hyperlink = link(id) }
        end,
        PickupContainerItem = function() return nil end,
    })
    override("C_Item.GetItemInfo", function(id)
        local it = ITEMS[id]
        if not it then return nil end
        return it.name, link(id), it.q, it.ilvl, 1, "x", "x", it.stack or 1,
            it.equip or "", "icon", it.sell, it.classID, it.sub, it.bind or 0
    end)
    override("C_Item.GetItemInfoInstant", function(id)
        local it = ITEMS[id]
        if not it then return nil end
        return id, "x", "x", it.equip or "", "icon", it.classID, it.sub
    end)
end

local function installWorld(contents)
    override("GetTime", function() return 1000 end)
    override("time", function() return 1000 end)
    override("InCombatLockdown", function() return false end)
    override("GetCurrentKeyBoardFocus", function() return nil end)
    override("IsShiftKeyDown", function() return false end)
    override("UnitName", function() return ME, nil end)
    override("UnitClass", function() return "Warrior", "WARRIOR" end)
    override("UnitFactionGroup", function() return "Alliance", "Alliance" end)
    override("UnitLevel", function() return 60 end)
    override("GetInventorySlotInfo", function(name) return SLOT_NUM[name] or 5, name end)
    override("GetInventoryItemLink", function(_, body)
        for loc, num in pairs(SLOT_NUM) do
            if num == body then
                local id = WORN[loc]
                return id and link(id) or nil
            end
        end
        return nil
    end)
    override("C_Timer", { After = function(delay, fn) if fn then fn() end end })
    installBags(contents)
    installSets()
end

-- Frames created at LOAD: the addon's own event watchers (Core's binder, the
-- Equip watcher, ...). The client delivers an event only to the frames that
-- REGISTERED it, so the suite records each frame's registrations and does the
-- same -- a watcher that forgot RegisterEvent is then visibly deaf.
local bootFrames
local bootEvents            -- event name -> true, over every frame created at load

local function fireEvent(event, ...)
    local fired = 0
    for _, f in ipairs(bootFrames or {}) do
        local cb = f.__scripts and f.__scripts.OnEvent
        local listens = f.__events and f.__events[event]
        if cb and listens then pcall(cb, f, event, ...); fired = fired + 1 end
    end
    return fired
end

--- Load the addon over a bag world and deliver PLAYER_LOGIN (the login read the
--- card asks for). Returns ns, and the chat lines the addon printed.
local function boot(files, contents, opts)
    opts = opts or {}
    reset()
    installWorld(contents or { [0] = { SET_A, SET_A, SET_A, SET_B, PLAIN_A, PLAIN_B } })
    if opts.noApi then override("C_EquipmentSet", nil) end
    local chat = {}
    override("print", function(...)
        local parts = {}
        for i = 1, select("#", ...) do parts[#parts + 1] = tostring((select(i, ...))) end
        chat[#chat + 1] = table.concat(parts, " ")
    end)
    bootFrames = {}
    bootEvents = {}
    local baseCreate = _G.CreateFrame
    local baseRegister = baseCreate("Frame").RegisterEvent
    override("CreateFrame", function(kind, name, parent, template)
        local w = baseCreate(kind, name, parent, template)
        bootFrames[#bootFrames + 1] = w
        w.__events = {}
        w.RegisterEvent = function(self, event)
            self.__events[event] = true
            bootEvents[event] = true
            return baseRegister(self, event)
        end
        return w
    end)
    local ns = loadFresh(files)
    if type(ns.Alts) == "table" and opts.bank ~= false then ns.Alts:Set("bank", BANK) end
    fireEvent("PLAYER_LOGIN")
    return ns, chat
end

local function rowsFor(rows, id)
    local found = {}
    for _, r in ipairs(rows or {}) do
        if type(r) == "table" and type(r.entry) == "table" and r.entry.itemID == id then
            found[#found + 1] = r
        end
    end
    return found
end

local function entryOf(ns, id)
    for _, e in ipairs(ns.Scan:All()) do
        if e.itemID == id then return e end
    end
    return nil
end

-- ------------------------------------------------------------------ the RUN
local function run(files)
    -- ================================================================== 1
    -- DETECTION is the client's, keyed by itemID, and it re-reads.
    do
        -- the client's id list is an array with HOLES (one entry per inventory
        -- slot): index 2 is unassigned and SET_B sits behind it.
        SETS = { [101] = { name = "Bulwark", items = { [1] = SET_A, [3] = SET_B } },
                 [102] = { name = "Fishing", items = { PLAIN_A } } }
        local ns = boot(files)
        local equip = ns.Equip
        check("[1] Logic/Equip.lua is wired as ns.Equip", type(equip) == "table"
            and type(equip.Refresh) == "function" and type(equip.SetName) == "function")
        local info = equip and equip.Info() or {}
        check("[1] the login read enumerated both saved sets", info.sets == 2 and info.read == 2,
            ("sets=%s read=%s api=%s"):format(tostring(info.sets), tostring(info.read), tostring(info.api)))
        check("[1] api=ok names the namespace that answered", info.api == "ok", tostring(info.api))
        check("[1] both set items are protected, keyed by itemID", equip.SetName(SET_A) == "Bulwark"
            and equip.SetName(SET_B) == "Bulwark", tostring(equip.SetName(SET_A)) .. "/" .. tostring(equip.SetName(SET_B)))
        check("[1] the other set's item is protected under ITS set's name",
            equip.SetName(PLAIN_A) == "Fishing", tostring(equip.SetName(PLAIN_A)))
        check("[1] an item in no set is not protected", equip.SetName(59595) == nil,
            tostring(equip.SetName(59595)))
        check("[1] a HOLE in the client's id list does not stop the read",
            info.ids == 3 and equip.SetName(SET_B) == "Bulwark", tostring(info.ids))
        -- the client owns the truth: drop a set, Refresh, the item is free again.
        SETS[101] = nil
        equip.Refresh()
        check("[1] a deleted set stops protecting its items on the next read",
            equip.SetName(SET_A) == nil and equip.SetName(SET_B) == nil,
            tostring(equip.SetName(SET_A)))
        check("[1] ...and the surviving set still does", equip.SetName(PLAIN_A) == "Fishing",
            tostring(equip.SetName(PLAIN_A)))
    end

    -- ================================================================== 2
    -- THE VERDICT: equip, with its own sentence, above vendor/AH/keep.
    do
        SETS = { [101] = { name = "Bulwark", items = { SET_A, SET_B } } }
        local ns = boot(files)
        ns.Judge:Verdicts()
        local a = rowsFor(ns.Judge.last.rows, SET_A)[1]
        check("[2] an unbound set item with a vendor price answers equip",
            a and a.verdict == "equip", a and tostring(a.verdict))
        check("[2] ...and says which set holds it", a and a.reason == "In equipment set Bulwark",
            a and tostring(a.reason))
        check("[2] ...and carries no destination (nothing can mail it)", a and a.to == nil,
            a and tostring(a.to))
        local plain = rowsFor(ns.Judge.last.rows, PLAIN_A)[1]
        check("[2] CONTROL: the same item outside a set still reads vendor",
            plain and plain.verdict == "vendor", plain and tostring(plain.verdict))
        -- the keep cap and the floor are later passes; the verdict is the judge's.
        ns.db.keepCounts = { [SET_A] = 1 }
        ns.Judge:Verdicts()
        local capped = rowsFor(ns.Judge.last.rows, SET_A)[1]
        check("[2] a keep cap never turns a set item into a mail row",
            capped and capped.verdict == "equip" and capped.to == nil,
            capped and (tostring(capped.verdict) .. "/" .. tostring(capped.to)))
    end

    -- ================================================================== 3
    -- BoP: the WORD yields, the VERDICT does not.
    do
        SETS = { [101] = { name = "Bulwark", items = { SET_B } } }
        local ns = boot(files)
        ns.Judge:Verdicts()
        local b = rowsFor(ns.Judge.last.rows, SET_B)[1]
        check("[3] a BoP set item is still equip (the bound ladder would sell it)",
            b and b.verdict == "equip", b and tostring(b.verdict))
        check("[3] ...and its sentence leads with the client's own word",
            b and b.reason == "BoP - In equipment set Bulwark", b and tostring(b.reason))
        -- a bound item bound by the flag only: the safe word, same verdict.
        ITEMS[SET_B].bind = 2
        ITEMS[SET_B].boundFlag = true
        local ns2 = boot(files)
        ns2.Judge:Verdicts()
        local b2 = rowsFor(ns2.Judge.last.rows, SET_B)[1]
        check("[3] a bound-by-flag set item says Soulbound, not BoP",
            b2 and b2.reason == "Soulbound - In equipment set Bulwark", b2 and tostring(b2.reason))
        ITEMS[SET_B].bind = 1
        ITEMS[SET_B].boundFlag = nil
        -- control: the bound, non-set twin keeps today's vendor sentence.
        local ns3 = boot(files)
        ns3.Judge:Verdicts()
        local pb = rowsFor(ns3.Judge.last.rows, PLAIN_B)[1]
        check("[3] CONTROL: a bound non-set plate is still vendor trash",
            pb and pb.verdict == "vendor" and has(pb.reason, "Vendor"),
            pb and (tostring(pb.verdict) .. "/" .. tostring(pb.reason)))
    end

    -- ================================================================== 4
    -- OVERRIDES: refused with the gate, and inert when they predate the set.
    do
        SETS = { [101] = { name = "Bulwark", items = { SET_A } } }
        local ns = boot(files)
        local ok, why = ns.Judge:SetOverride(SET_A, "vendor")
        check("[4] a manual vendor call on a set item is refused", ok == false, tostring(ok))
        check("[4] ...and the refusal names the set", why == "it is in equipment set Bulwark",
            tostring(why))
        local okKeep, whyKeep = ns.Judge:SetOverride(SET_A, "keep")
        check("[4] the KEEP override is refused too (the category is a floor)",
            okKeep == false and whyKeep == "it is in equipment set Bulwark", tostring(whyKeep))
        check("[4] nothing was written", ns.db.overrides == nil
            or ns.db.overrides[SET_A] == nil)
        -- planted BEFORE the item joined a set: equip outranks it.
        ns.db.overrides = { [SET_A] = { verdict = "vendor" } }
        ns.Judge:Verdicts()
        local row = rowsFor(ns.Judge.last.rows, SET_A)[1]
        check("[4] an override saved before the item joined a set is inert",
            row and row.verdict == "equip", row and tostring(row.verdict))
        -- the control item still takes an override normally.
        local okPlain = ns.Judge:SetOverride(PLAIN_A, "keep")
        check("[4] CONTROL: a non-set item still accepts an override", okPlain == true)
    end

    -- ================================================================== 5
    -- NOT HANDLED: every surface that could carry it away refuses.
    do
        SETS = { [101] = { name = "Bulwark", items = { SET_A } } }
        local ns = boot(files)
        ns.Judge:Verdicts()
        local setEntry = entryOf(ns, SET_A)
        local plainEntry = entryOf(ns, PLAIN_A)
        check("[5] the fixtures are in the bags", type(setEntry) == "table"
            and type(plainEntry) == "table")

        -- 5a. DeliveryTo is what Fill and the AH pile read for a destination.
        local toSet = ns.Judge.DeliveryTo({ verdict = "mail", to = BANK, entry = setEntry })
        local toPlain = ns.Judge.DeliveryTo({ verdict = "mail", to = BANK, entry = plainEntry })
        check("[5] a set item never carries a mail/AH destination", toSet == nil, tostring(toSet))
        check("[5] CONTROL: the same row for a non-set item still does", toPlain == BANK,
            tostring(toPlain))

        -- 5b. A STALE row (judged before the item joined the set) reaching the
        -- vendor panel: the panel's own lock refuses it.
        local realVerdicts = ns.Judge.Verdicts
        ns.Judge.Verdicts = function()
            return {
                { verdict = "vendor", reason = "Vendor 5s", entry = setEntry },
                { verdict = "vendor", reason = "Vendor 5s", entry = plainEntry },
            }
        end
        local staged = ns.VendorPanel.Collect()
        local ids = {}
        for _, g in ipairs(staged) do ids[#ids + 1] = g.itemID end
        local vendorHasSet = false
        for _, id in ipairs(ids) do if id == SET_A then vendorHasSet = true end end
        check("[5] the vendor panel stages no set item", vendorHasSet == false,
            table.concat(ids, ","))
        local vendorHasPlain = false
        for _, id in ipairs(ids) do if id == PLAIN_A then vendorHasPlain = true end end
        check("[5] CONTROL: it still stages the non-set item", vendorHasPlain == true,
            table.concat(ids, ","))

        -- 5c. ...and the same for the AH pile.
        ns.Judge.Verdicts = function()
            return {
                { verdict = "auction", reason = "AH 9g", entry = setEntry },
                { verdict = "auction", reason = "AH 9g", entry = plainEntry },
            }
        end
        local pile = ns.AuctionPanel and ns.AuctionPanel.Collect and ns.AuctionPanel.Collect() or {}
        local ahHasSet, ahHasPlain = false, false
        for _, g in ipairs(pile) do
            if g.itemID == SET_A then ahHasSet = true end
            if g.itemID == PLAIN_A then ahHasPlain = true end
        end
        check("[5] the AH panel stages no set item", ahHasSet == false)
        check("[5] CONTROL: it still stages the non-set item", ahHasPlain == true)
        ns.Judge.Verdicts = realVerdicts

        -- 5d. The floor/cap pass counts it as a SKIP, never as stock or surplus.
        ns.db.keepCounts = { [SET_A] = 1 }
        ns.Judge:Verdicts()
        local kept = rowsFor(ns.Judge.last.rows, SET_A)[1]
        check("[5] the cap pass leaves the set row alone", kept and kept.verdict == "equip"
            and kept.sendCount == nil and kept.to == nil,
            kept and (tostring(kept.verdict) .. "/" .. tostring(kept.sendCount)))
        check("[5] ...and says it skipped it as 'equip'", (ns.Judge.skipped.equip or 0) >= 1,
            tostring(ns.Judge.skipped.equip))
        ns.db.keepCounts = nil
    end

    -- ================================================================== 6
    -- VISIBLE: the EQUIP section draws first; no set items, no section.
    do
        SETS = { [101] = { name = "Bulwark", items = { SET_A, SET_B } } }
        -- a KEEP row in the same bag, so "drawn before keep" is a real ordering
        -- and not an empty-section coincidence.
        local ns = boot(files, { [0] = { SET_A, SET_A, SET_A, SET_B, PLAIN_A, PLAIN_B, KEEP } })
        local shownOk, shownErr = pcall(function() ns.Main:Toggle() end)
        check("[6] the window builds over the fixtures", shownOk == true, tostring(shownErr))
        local info = shownOk and ns.Main.LayoutInfo() or nil
        check("[6] the layout reports its sections", type(info) == "table"
            and type(info.sections) == "table", type(info))
        local first = info and info.sections and info.sections[1] or nil
        check("[6] EQUIP is the FIRST section drawn", first and first.key == "equip",
            first and tostring(first.key))
        check("[6] ...with the section's own label", first and first.label == "Equip",
            first and tostring(first.label))
        -- the LIST draws one row per itemID (GroupRows), so the pile is two
        -- rows however many stacks the bags hold.
        check("[6] ...and one drawn row per set item", first and first.count == 2,
            first and tostring(first.count))
        local second = info and info.sections and info.sections[2] or nil
        -- QM-256: KEEP and LOOK are one STAY section (key `stay`).
        check("[6] ...and Stay still follows it", second and second.key == "stay",
            second and tostring(second.key))
        check("[6] the summary bar counts the pile", has(info and info.summary, "equip 2"),
            info and tostring(info.summary))
        -- the row is drawn, not hidden: every stack of both set items is still
        -- a row in the list (SET_A is three stacks + SET_B one).
        local shownRows, sawA, sawB = 0, false, false
        for _, r in ipairs(ns.Judge.last.rows or {}) do
            if r.verdict == "equip" then
                shownRows = shownRows + 1
                if r.entry.itemID == SET_A then sawA = true end
                if r.entry.itemID == SET_B then sawB = true end
            end
        end
        check("[6] every stack of both set items is still a row (never hidden)",
            shownRows == 4 and sawA and sawB,
            ("rows=%d A=%s B=%s"):format(shownRows, tostring(sawA), tostring(sawB)))

        -- no set at all: no section, no token.
        SETS = {}
        local ns2 = boot(files)
        local ok2 = pcall(function() ns2.Main:Toggle() end)
        local info2 = ok2 and ns2.Main.LayoutInfo() or nil
        local anyEquip = false
        for _, s in ipairs(info2 and info2.sections or {}) do
            if s.key == "equip" then anyEquip = true end
        end
        check("[6] with no set items there is NO EQUIP section", anyEquip == false)
        check("[6] ...and the summary carries no equip token",
            not has(info2 and info2.summary, "equip"), info2 and tostring(info2.summary))
    end

    -- ================================================================== 6b
    -- QM-256 rule 5: a row that carries no ROUTE carries no chip. EQUIP rows and
    -- conjured rows are FLOORS (the row's reason says why), and the pool is
    -- reused, so the chip must come back on a widget that drew one of them and
    -- now draws a normal row. Without the `Show()` in FillRow's else branch a
    -- whole list of reused widgets stays blank -- and nothing caught either half.
    do
        ITEMS[CONJ] = { name = "Conjured Spring Water", classID = 0, sub = 0, ilvl = 1,
                        q = 1, sell = 25, bind = 0 }
        -- Rows live under the scroll content and carry the entry they drew.
        local function drawnRows()
            local list = {}
            local content = rawget(_G, "FacteurScrollContent")
            for _, kid in ipairs((content and rawget(content, "__children")) or {}) do
                if rawget(kid, "__shown") and rawget(kid, "__entry") ~= nil then
                    list[#list + 1] = kid
                end
            end
            return list
        end
        local function rowFor(id)
            for _, w in ipairs(drawnRows()) do
                if w.__entry and w.__entry.itemID == id then return w end
            end
        end
        local function openWindow(ns, what)
            local ok, err = pcall(function() ns.Main:Toggle() end)
            check("[6b] the window builds over the " .. what .. " world", ok == true, tostring(err))
            -- the equip section opens folded, like every section but STAY: a row
            -- the player cannot see is not a row a chip pin can read.
            local opened = _G.OpenEverySection(ns)
            check("[6b] the folded sections open (the player's own click)",
                type(opened) == "number", tostring(opened))
        end

        -- (a) EQUIP: the set is present. Two worlds on purpose -- the reuse test
        -- below needs a widget whose NEXT row is a route, so the conjured row
        -- (also chip-less) gets its own world instead of shifting the pool.
        SETS = { [101] = { name = "Bulwark", items = { SET_A } } }
        local ns = boot(files, { [0] = { SET_A, PLAIN_A, KEEP } })
        openWindow(ns, "equip")
        local equipW, keepW = rowFor(SET_A), rowFor(KEEP)
        check("[6b] the equip and keep rows are both drawn",
            equipW ~= nil and keepW ~= nil,
            ("equip=%s keep=%s"):format(tostring(equipW ~= nil), tostring(keepW ~= nil)))
        check("[6b] an EQUIP row draws no chip at all",
            equipW and rawget(equipW.chip, "__shown") == false,
            equipW and tostring(rawget(equipW.chip, "__shown")))
        check("[6b] ...while the keep row beside it still wears STAY",
            keepW and rawget(keepW.chip, "__shown") == true
            and has(fsText(keepW.chip.label), "STAY"),
            keepW and (tostring(rawget(keepW.chip, "__shown")) .. "/" .. fsText(keepW.chip.label)))

        -- (b) the pool's reuse: the set is deleted, the same widgets draw normal
        -- rows, and every chip that was hidden must be drawn again.
        local was, reused, redrawn = {}, 0, 0
        for _, w in ipairs(drawnRows()) do was[w] = w.__verdict end
        SETS = {}
        fireEvent("EQUIPMENT_SETS_CHANGED")
        ns.Judge:Verdicts()
        local refreshOk, refreshErr = pcall(function() ns.Main.Refresh() end)
        check("[6b] the list redraws without the set", refreshOk == true, tostring(refreshErr))
        local stillEquip = 0
        for _, w in ipairs(drawnRows()) do
            if w.__verdict == "equip" then stillEquip = stillEquip + 1 end
            if was[w] == "equip" and w.__verdict ~= "equip" then
                reused = reused + 1
                if rawget(w.chip, "__shown") == true then redrawn = redrawn + 1 end
            end
        end
        check("[6b] the equip verdict is gone from the list", stillEquip == 0, tostring(stillEquip))
        check("[6b] the pool reuses an equip widget for a normal row", reused >= 1, tostring(reused))
        check("[6b] ...and every reused widget draws its chip again", reused > 0 and redrawn == reused,
            tostring(redrawn) .. "/" .. tostring(reused))

        -- (c) CONJURED: a KEEP row that wears no chip -- the reason says why.
        SETS = {}
        local ns2 = boot(files, { [0] = { CONJ, KEEP } })
        openWindow(ns2, "conjured")
        local conjW, keepW2 = rowFor(CONJ), rowFor(KEEP)
        check("[6b] the conjured row is drawn as a keep row with the conjured sentence",
            conjW ~= nil and conjW.__verdict == "keep"
            and conjW.__reason == ns2.Judge.CONJURED_KEEP_WHY,
            conjW and (tostring(conjW.__verdict) .. "/" .. tostring(conjW.__reason)))
        check("[6b] a conjured row draws no chip either",
            conjW and rawget(conjW.chip, "__shown") == false,
            conjW and tostring(rawget(conjW.chip, "__shown")))
        check("[6b] ...and the keep row beside it still wears STAY",
            keepW2 and rawget(keepW2.chip, "__shown") == true
            and has(fsText(keepW2.chip.label), "STAY"),
            keepW2 and (tostring(rawget(keepW2.chip, "__shown")) .. "/" .. fsText(keepW2.chip.label)))
        ITEMS[CONJ] = nil
    end

    -- ================================================================== 7
    -- /fac debug: the snapshot line and the section count.
    do
        SETS = { [101] = { name = "Bulwark", items = { SET_A, SET_B } } }
        local ns = boot(files)
        pcall(function() ns.Main:Toggle() end)
        local ok, text = pcall(ns.Debug.Build)
        text = ok and type(text) == "string" and text or ""
        check("[7] the dump builds with the EQUIP section", ok == true, tostring(text))
        check("[7] the equip: line reports what the client answered",
            has(text, "equip      : api=ok sets=1 read=1 ids=2"),
            text:match("\nequip%s+:[^\n]*") or "no equip line")
        check("[7] the sections: line carries the EQUIP count",
            has(text, "equip 2"), text:match("\nsections%s+:[^\n]*") or "no sections line")
        -- and it is READ-ONLY: a second dump is the same bytes.
        local ok2, text2 = pcall(ns.Debug.Build)
        check("[7] the dump does not move what it prints", ok2 and text2 == text,
            ok2 and tostring(#tostring(text2)) .. " vs " .. tostring(#text))
    end

    -- ================================================================== 8
    -- EVENTS: the client's change event re-reads; no namespace = feature off.
    do
        SETS = { [101] = { name = "Bulwark", items = { SET_A } } }
        local ns = boot(files)
        check("[8] at login only the set's own item is protected",
            ns.Equip.SetName(SET_B) == nil and ns.Equip.SetName(SET_A) == "Bulwark")
        -- the player saves the helm into the set in game: the client fires it.
        SETS[101].items = { SET_A, SET_B }
        local fired = fireEvent("EQUIPMENT_SETS_CHANGED")
        check("[8] EQUIPMENT_SETS_CHANGED is registered and delivered",
            bootEvents["EQUIPMENT_SETS_CHANGED"] == true and fired > 0,
            ("registered=%s fired=%s"):format(
                tostring(bootEvents["EQUIPMENT_SETS_CHANGED"]), tostring(fired)))
        check("[8] ...and the new item is protected without a /reload",
            ns.Equip.SetName(SET_B) == "Bulwark", tostring(ns.Equip.SetName(SET_B)))

        -- the probe's NO-GO case: no C_EquipmentSet at all.
        SETS = { [101] = { name = "Bulwark", items = { SET_A } } }
        local ns2 = boot(files, nil, { noApi = true })
        local info = ns2.Equip.Info()
        check("[8] no C_EquipmentSet: the feature is off and says so",
            info.api == "none" and info.ids == 0,
            ("api=%s ids=%s"):format(tostring(info.api), tostring(info.ids)))
        ns2.Judge:Verdicts()
        local row = rowsFor(ns2.Judge.last.rows, SET_A)[1]
        check("[8] ...and every verdict is exactly today's (vendor, fail-open)",
            row and row.verdict == "vendor", row and tostring(row.verdict))
        check("[8] ...the addon still loads and judges", type(ns2.Judge) == "table"
            and #(ns2.Judge.last.rows or {}) == 6, tostring(#(ns2.Judge.last.rows or {})))
    end

    -- ================================================================== 9
    -- The chip click is a door that is locked: no per-item escape this card.
    do
        SETS = { [101] = { name = "Bulwark", items = { SET_A } } }
        local ns, chat = boot(files)
        local entry = entryOf(ns, SET_A)
        ns.Main.ClickChip({ __entry = entry, __verdict = "equip" })
        local said = false
        for _, line in ipairs(chat) do
            if has(line, "it is in equipment set Bulwark") then said = true end
        end
        check("[9] a chip click on an EQUIP row prints the gate", said,
            table.concat(chat, " | "))
        check("[9] ...and writes no override", ns.db.overrides == nil
            or ns.db.overrides[SET_A] == nil,
            ns.db.overrides and tostring(ns.db.overrides[SET_A] and ns.db.overrides[SET_A].verdict))
        ns.Judge:Verdicts()
        local row = rowsFor(ns.Judge.last.rows, SET_A)[1]
        check("[9] ...so the row is still equip", row and row.verdict == "equip",
            row and tostring(row.verdict))
        -- the control: the same press on a non-set row still moves it.
        local plainEntry = entryOf(ns, PLAIN_A)
        ns.Main.ClickChip({ __entry = plainEntry, __verdict = "vendor" }, true)
        local moved = ns.db.overrides and ns.db.overrides[PLAIN_A]
        check("[9] CONTROL: a non-set row's chip still takes the click",
            type(moved) == "table", tostring(moved))
    end

    -- ================================================================== 10
    -- QM-189: BANK is a real verdict behind ONE switch (ns.db.flags.bank,
    -- absent = OFF). It writes the existing override shape with `to = nil`,
    -- creates NO second ledger, and DeliveryTo refuses it in every state.
    do
        SETS = {}
        local ns = boot(files, { [0] = { SET_A, SET_B, PLAIN_A, PLAIN_B, KEEP } })
        local off, offWhy = ns.Judge:SetOverride(PLAIN_A, "bank")
        check("[10] flag off: a bank override is refused", off == false, tostring(off))
        check("[10] ...and the refusal names the switch", offWhy == "the bank category is off",
            tostring(offWhy))
        check("[10] ...writing nothing", ns.db.overrides == nil or ns.db.overrides[PLAIN_A] == nil,
            ns.db.overrides and tostring(ns.db.overrides[PLAIN_A]))
        check("[10] flag off: Judge.BankOn() is false", ns.Judge.BankOn() == false,
            tostring(ns.Judge.BankOn()))

        local on = ns.Judge.SetBankFlag(true)
        check("[10] the switch writes ns.db.flags.bank = true",
            on == true and ns.db.flags.bank == true, tostring(on) .. "/" .. tostring(ns.db.flags.bank))
        check("[10] ...and BankOn reads it back", ns.Judge.BankOn() == true)

        local okB, whyB = ns.Judge:SetOverride(PLAIN_A, "bank")
        local ov = ns.db.overrides and ns.db.overrides[PLAIN_A]
        check("[10] a bank call is accepted", okB == true, tostring(whyB))
        check("[10] ...in the existing {verdict,to,at} shape with to = nil",
            type(ov) == "table" and ov.verdict == "bank" and ov.to == nil and ov.at ~= nil,
            type(ov) == "table" and (tostring(ov.verdict) .. "/" .. tostring(ov.to)) or tostring(ov))
        check("[10] ...and creates NO second ledger (ns.db.bank stays nil)", ns.db.bank == nil,
            tostring(ns.db.bank))

        ns.Judge:Verdicts()
        local row = rowsFor(ns.Judge.last.rows, PLAIN_A)[1]
        check("[10] the judged row reads `bank` with the player's own word",
            row and row.verdict == "bank" and row.reason == "You set this",
            row and (tostring(row.verdict) .. "/" .. tostring(row.reason)))
        check("[10] ...and carries no destination", row and row.to == nil, row and tostring(row.to))

        -- DeliveryTo is asked by Fill, the AH pile and every panel: a bank row
        -- -- even one a stale record gave a `to` -- is never a delivery.
        local entry = entryOf(ns, PLAIN_A)
        local named = ns.Judge.DeliveryTo({ verdict = "bank", to = BANK, entry = entry })
        check("[10] DeliveryTo refuses a bank row that names a toon", named == nil, tostring(named))
        check("[10] ...and one with no to at all",
            ns.Judge.DeliveryTo({ verdict = "bank", entry = entry }) == nil)
        -- QM-199: the floor pass that used to answer Fill here is retired with
        -- the account-wide floor; the delivery gate above is the whole answer now.
        check("[10] ...and the retired floor fill helper is gone, not shadowed",
            ns.Judge.FillLine == nil and ns.Judge.ApplyFloors == nil,
            tostring(ns.Judge.FillLine) .. "/" .. tostring(ns.Judge.ApplyFloors))

        -- A soulbound item never becomes a bank row (spec §6); the gate names the
        -- item's own word (KEEP is bindType 1 -> BoP, block [3]'s pin).
        local okBound, boundWhy = ns.Judge:SetOverride(KEEP, "bank")
        check("[10] a soulbound item is refused a bank call", okBound == false, tostring(okBound))
        check("[10] ...with its gate sentence",
            boundWhy == "BoP - a bank row stages stock for another toon", tostring(boundWhy))

        -- ...and the equipment-set floor outranks the category, exactly as it
        -- outranks every other override (block [4]'s rule).
        SETS = { [101] = { name = "Bulwark", items = { PLAIN_A } } }
        ns.Equip.Refresh()
        local okSet, whySet = ns.Judge:SetOverride(PLAIN_A, "bank")
        check("[10] an equipment-set item refuses the bank call and names the set",
            okSet == false and whySet == "it is in equipment set Bulwark", tostring(whySet))

        -- Switching the category off makes a saved call read as NO call. The set
        -- is empty again first, or the EQUIP floor would answer above the saved
        -- record and this check would pass whatever the switch did.
        SETS = {}
        ns.Equip.Refresh()
        ns.Judge.SetBankFlag(false)
        check("[10] flipping the switch off clears the saved key", ns.db.flags.bank == nil,
            tostring(ns.db.flags.bank))
        ns.Judge:Verdicts()
        local stale = rowsFor(ns.Judge.last.rows, PLAIN_A)[1]
        check("[10] ...so the saved bank row reads the automatic verdict (vendor), not bank",
            stale and stale.verdict == "vendor", stale and tostring(stale.verdict))
    end

    -- ================================================================== 11
    -- VISIBLE: QM-256 -- ONE chip per ROUTE (STAY / BANK / VAULT / DE / VEND),
    -- each in its category's colour and tag, and the walk is those stops in
    -- order: a normal toon is STAY -> BANK -> DE -> VEND, the bank alt's second
    -- stop is VAULT instead (it has no BANK route to itself), and a category
    -- that is switched off is no stop at all.
    do
        SETS = {}
        -- A NORMAL TOON: four chips, none of them VAULT, and no stop is bank.
        local nsOff = boot(files)
        pcall(function() nsOff.Main:Toggle() end)
        local offChip = nsOff.Main.filterChips and nsOff.Main.filterChips.bank
        check("[11] a normal toon draws no VAULT chip", offChip == nil, tostring(offChip))
        local vOff = nsOff.Main.NextVerdict({ itemID = PLAIN_A }, "keep", false)
        check("[11] a chip click out of KEEP lands on BANK", nsOff.Main.RouteOf(vOff) == "bank",
            tostring(vOff))
        local backOff = nsOff.Main.NextVerdict({ itemID = PLAIN_A }, "keep", true)
        check("[11] ...and backwards still lands on VEND", nsOff.Main.RouteOf(backOff) == "vend",
            tostring(backOff))

        -- The BANK chip is the mail verdict's stop: mail and auction are ONE
        -- route, so the chip that mutes the route is the one the walk reaches.
        local ns = boot(files, { [0] = { SET_A, PLAIN_A, PLAIN_B, KEEP } })
        ns.Judge.SetBankFlag(true)
        local builtOk, builtErr = pcall(function() ns.Main:Toggle() end)
        check("[11] the window builds with the switch on", builtOk == true, tostring(builtErr))
        local chip = ns.Main.filterChips and ns.Main.filterChips.mail
        check("[11] the filter row draws a BANK chip", chip ~= nil, tostring(chip))
        local label = fsText(chip and chip.label)
        check("[11] ...in the category's own colour and tag", has(label, "|cffffd200BANK|r"), label)
        -- the hue is a MEASUREMENT, not a taste: >= 120 RGB units from every
        -- other chip's drawn colour (the tags must be told apart by eye).
        local mineR, mineG, mineB = rgbOf("ffffd200")
        local nearest, nearestName = 1e9, "none"
        for _, v in ipairs({ "keep", "disenchant", "vendor" }) do
            local hex = labelHex(ns.Main.filterChips and ns.Main.filterChips[v])
            if hex then
                local r, g, b = rgbOf(hex)
                local d = math.sqrt((mineR - r) ^ 2 + (mineG - g) ^ 2 + (mineB - b) ^ 2)
                if d < nearest then nearest, nearestName = d, v end
            end
        end
        check("[11] ...at least 120 RGB units from every other tag", nearest >= 120,
            ("nearest=%s %.1f"):format(tostring(nearestName), nearest))
        check("[11] the chip tag is BANK", ns.Main.VerdictTag("mail") == "BANK",
            tostring(ns.Main.VerdictTag("mail")))
        check("[11] the tooltip word is Bank", ns.Main.VerdictWord("mail") == "Bank",
            tostring(ns.Main.VerdictWord("mail")))

        local fwd = ns.Main.NextVerdict({ itemID = PLAIN_A }, "keep", false)
        check("[11] a chip click out of KEEP lands on BANK", fwd == "mail" and ns.Main.RouteOf(fwd) == "bank",
            tostring(fwd) .. "/" .. tostring(ns.Main.RouteOf(fwd)))
        local back = ns.Main.NextVerdict({ itemID = PLAIN_A }, "keep", true)
        check("[11] shift-click out of KEEP wraps back to VEND", back == "vendor", tostring(back))
        local fromBank = ns.Main.NextVerdict({ itemID = PLAIN_A }, "mail", false)
        check("[11] ...and BANK walks on to DE", fromBank == "disenchant", tostring(fromBank))

        -- The drawn list: its own section, labelled, right after Stay, counted
        -- in the summary (the fixtures hold a keep row so the order is real).
        local okR, whyR = ns.Judge:SetOverride(PLAIN_A, "bank")
        check("[11] the row's own click writes a bank call", okR == true, tostring(whyR))
        ns.Main.Refresh()
        local info = ns.Main.LayoutInfo()
        local at
        for i, s in ipairs(info and info.sections or {}) do
            if s.key == "bank" then at = i end
        end
        check("[11] a bank row draws under its own section", at ~= nil, info and tostring(info.summary))
        local sec = at and info.sections[at] or nil
        check("[11] ...labelled Vault", sec and sec.label == "Vault", sec and tostring(sec.label))
        local prev = at and at > 1 and info.sections[at - 1] or nil
        check("[11] ...right after Stay", prev and prev.key == "stay", prev and tostring(prev.key))
        check("[11] the summary counts it", has(info and info.summary, "vault 1"),
            info and tostring(info.summary))

        -- THE BANK ALT: its second stop is VAULT -- its own staging pile, the
        -- only toon that can act on it -- drawn only while the category is on.
        local nsAlt = boot(files, { [0] = { SET_A, PLAIN_A, PLAIN_B, KEEP } })
        nsAlt.db.roles.bank = ME                       -- the toon playing IS the bank alt
        nsAlt.Judge.SetBankFlag(true)
        local altOk, altErr = pcall(function() nsAlt.Main:Toggle() end)
        check("[11] the bank alt builds with the category on", altOk == true, tostring(altErr))
        local vaultChip = nsAlt.Main.filterChips and nsAlt.Main.filterChips.bank
        check("[11] the bank alt draws a VAULT chip", vaultChip ~= nil, tostring(vaultChip))
        local vlabel = fsText(vaultChip and vaultChip.label)
        check("[11] ...in its own colour and tag", has(vlabel, "|cffe05050VAULT|r"), vlabel)
        local altFwd = nsAlt.Main.NextVerdict({ itemID = PLAIN_A }, "keep", false)
        check("[11] the bank alt's walk out of KEEP lands on VAULT",
            altFwd == "bank" and nsAlt.Main.RouteOf(altFwd) == "vault", tostring(altFwd))
        local altNext = nsAlt.Main.NextVerdict({ itemID = PLAIN_A }, "bank", false)
        check("[11] ...and VAULT walks on to DE", altNext == "disenchant", tostring(altNext))
        -- switched off is no stop: the walk skips straight to DE and the chip is
        -- not drawn at all (QM-189's rule, now read through the route list).
        nsAlt.Judge.SetBankFlag(false)
        local altSkip = nsAlt.Main.NextVerdict({ itemID = PLAIN_A }, "keep", false)
        check("[11] ...with the category off the walk skips VAULT", altSkip == "disenchant",
            tostring(altSkip))
    end

    -- ================================================================== 12
    -- NOT A LEDGER: a bank row is the player's own call, so the floor/cap pass
    -- leaves it alone and no panel stages it.
    do
        SETS = {}
        local ns = boot(files, { [0] = { SET_A, PLAIN_A, PLAIN_B } })
        ns.Judge.SetBankFlag(true)
        ns.Judge:SetOverride(PLAIN_A, "bank")
        -- QM-199: an old save's account-wide floor is unread, and a per-toon
        -- HOLD on the banked item must not re-route the player's bank call either.
        ns.db.minPerToon = { [PLAIN_A] = 20 }
        ns.db.stock = { demetrius = { [tostring(PLAIN_A)] = { hold = 20, toon = ME } } }
        ns.Judge:Verdicts()
        local row = rowsFor(ns.Judge.last.rows, PLAIN_A)[1]
        check("[12] a floor never overwrites a bank call",
            row and row.verdict == "bank" and row.to == nil,
            row and (tostring(row.verdict) .. "/" .. tostring(row.to)))
        check("[12] ...and the pass counts it as an override skip",
            (ns.Judge.skipped.override or 0) >= 1, tostring(ns.Judge.skipped.override))
        ns.db.minPerToon = nil

        local entry = entryOf(ns, PLAIN_A)
        local realVerdicts = ns.Judge.Verdicts
        ns.Judge.Verdicts = function()
            return { { verdict = "bank", to = BANK, reason = "You set this", entry = entry } }
        end
        local staged = ns.VendorPanel and ns.VendorPanel.Collect and ns.VendorPanel.Collect() or {}
        local pile = ns.AuctionPanel and ns.AuctionPanel.Collect and ns.AuctionPanel.Collect() or {}
        ns.Judge.Verdicts = realVerdicts
        check("[12] the vendor panel stages no bank row", #staged == 0, #staged)
        check("[12] the AH panel stages no bank row", #pile == 0, #pile)
    end

    -- ================================================================== 13
    -- /fac debug: `bank: off` while the switch is off, the verdict + its shape
    -- while on, and a judged bank row placed by the dump.
    do
        SETS = {}
        local ns = boot(files, { [0] = { PLAIN_A } })
        pcall(function() ns.Main:Toggle() end)
        local okOff, textOff = pcall(ns.Debug.Build)
        textOff = okOff and type(textOff) == "string" and textOff or ""
        check("[13] the dump builds", okOff == true, #textOff)
        check("[13] ...and prints `bank      : off` while the switch is off",
            has(textOff, "bank       : off"), textOff:match("\nbank%s+:[^\n]*") or "no bank line")
        local _, again = pcall(ns.Debug.Build)
        check("[13] ...twice, byte for byte (read-only)", again == textOff, #tostring(again))

        ns.Judge.SetBankFlag(true)
        local okOn, textOn = pcall(ns.Debug.Build)
        textOn = okOn and type(textOn) == "string" and textOn or ""
        check("[13] with the switch on it says so, and what the verdict is",
            has(textOn, "bank       : on  (verdict=bank, no destination)"),
            textOn:match("\nbank%s+:[^\n]*") or "no bank line")

        ns.Judge:SetOverride(PLAIN_A, "bank")
        ns.Judge:Verdicts()
        local okRow, textRow = pcall(ns.Debug.Build)
        textRow = okRow and type(textRow) == "string" and textRow or ""
        check("[13] ...and the verdict row is placed by the dump",
            has(textRow, "bank 1x") and has(textRow, "You set this"),
            textRow:match("\n[^\n]*bank 1x[^\n]*") or "no bank row line")
    end

    out(("qm183: %d PASS, %d FAIL"):format(passes, failures))
    if failures > 0 then error("qm183 suite failures: " .. failures) end
end

RUN = run
