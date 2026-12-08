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
--   [7] /fac debug: the `equip:` line reports api/sets/read/ids and the
--       `sections:` line carries the EQUIP count.
--   [8] EVENTS + FAIL-OPEN: EQUIPMENT_SETS_CHANGED re-reads the client (a set
--       edited mid-session protects the new item); with NO C_EquipmentSet at all
--       the feature is off and every verdict is exactly today's.
--   [9] the chip click on an EQUIP row refuses with the gate and writes nothing
--       (per-item escapes are a separate card).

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

-- The items. SET_A / SET_B are in the set; PLAIN_A / PLAIN_B are shape-matched
-- controls (unbound gear with a vendor price / bound non-upgrade gear). All are
-- plate chests a WARRIOR can wear, so Judge's wear note never suffixes the
-- sentence under test.
local SET_A, SET_B, PLAIN_A, PLAIN_B, KEEP = 60001, 60002, 60003, 60004, 60005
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
        check("[6] ...and Keep still follows it", second and second.key == "keep",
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

    out(("qm183: %d PASS, %d FAIL"):format(passes, failures))
    if failures > 0 then error("qm183 suite failures: " .. failures) end
end

RUN = run
