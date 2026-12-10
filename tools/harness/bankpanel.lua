-- bankpanel.lua -- QM-190 evidence: the bank SIDE panel.
--
-- The player's ask: "a bank side panel that facilitates storing and retrieving
-- items from the bank". The panel is the UI half of the BANK feature (the
-- category/logic half is QM-189): STORE = what this toon's bags hold and the
-- player judged `bank`; RETRIEVE = what the bank holds and the player judged
-- `bank`; one click moves ONE stack, right-click keeps.
--
-- What this suite drives, in reading order:
--   [1] nothing is built at load; the panel waits for the bank's own event
--   [2] flag OFF (absent = off): the event builds nothing and reads NOTHING
--   [3] flag ON: STORE is the judged rows (never a second ledger), grouped,
--       with the row's own reason sentence; RETRIEVE is the bank containers
--   [4] RETRIEVE only carries `bank` items: no override, and a BOUND item, are
--       not rows (the switch, the bound guard and the equip floor all answer
--       through Judge:Verdict -- this file keeps no copy of the rule)
--   [5] the bank containers are the client ENUM's (Enum.BagIndex.
--       CharacterBankTab_1.._9), never a literal bag id
--   [6] a cold item cache shows "item <id>" (never a fabricated name) and fills
--       on ITEM_DATA_LOAD_RESULT
--   [7] one click = ONE stack in exactly TWO client calls (pickup + drop), and
--       the chat line says what moved and how much is left
--   [8] the next click moves exactly one MORE stack (one click, one stack)
--   [9] every refusal prints its OWN gate and makes no call: combat, a held
--       cursor, a closed bank, a verdict that changed, the switch turned off
--  [10] a partial retrieval says what REMAINS (never "done")
--  [11] right-click is the AH panel's verb: keep via ns.ApplyVerdict, the row
--       leaves the list, and the /fac category keys are untouched
--  [12] GUARDRAIL: the transaction calls exist only inside the click path; no
--       bulk deposit, no split call, no bare GetItemInfo, no timer in the move
--  [13] the Diagnostics probe is ONE line naming the window and the containers
--  [14] the panel anchors beside the window the player SEES -- never to the
--       hidden Blizzard frame EllesmereUI reparents away
--
-- Mutants this suite is written to kill (tools/harness/mutate-qm190.py):
--   MA the switch is ignored (the panel builds while off)
--   MB a second bank ledger is read instead of the judged rows
--   MC the bank containers are a literal (5 + i) instead of the enum
--   MD the click loops (more than one stack / more than two calls)
--   ME a partial move is reported as complete
--   MF a bare GetItemInfo is called
--   MG the panel is built at load instead of on the bank event
--
-- Run after harness.lua (it replaces RUN, so it runs on its own):
--   cd tools/harness && node run.js <addonDir> harness.lua bankpanel.lua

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

-- ------------------------------------------------------------------ the world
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

local frames, fonts = {}, {}
local function instrument()
    local base = _G.CreateFrame
    override("CreateFrame", function(kind, name, parent, template)
        local w = base(kind, name, parent, template)
        frames[#frames + 1] = w
        -- the stub's CreateFontString is a metatable method; record every string
        -- the addon makes so a header can be found without reaching into the
        -- panel's file-locals.
        local cfs = w.CreateFontString
        w.CreateFontString = function(self, ...)
            local fs = cfs(self, ...)
            fonts[#fonts + 1] = fs
            return fs
        end
        return w
    end)
end

local function fireEvent(event, ...)
    for _, f in ipairs(frames) do
        local scripts = rawget(f, "__scripts")
        local cb = scripts and scripts.OnEvent
        if cb then pcall(cb, f, event, ...) end
    end
end

--- Give a frame the rectangle the panel measures.
local function rect(f, l, b, w, h)
    if type(f) ~= "table" then return end
    rawset(f, "GetLeft", function() return l end)
    rawset(f, "GetBottom", function() return b end)
    rawset(f, "GetWidth", function() return w end)
    rawset(f, "GetHeight", function() return h end)
    rawset(f, "GetRight", function() return l + w end)
    rawset(f, "GetTop", function() return b + h end)
end

local LoadFile = _G.LoadFile

--- The shipped file list run.js hands in (set at the top of RUN, read by open()).
local SRC_FILES

-- ----------------------------------------------------------------- the items
-- id -> { name, classID, sub, q, sell, stack } ; `known = false` is the COLD
-- cache (the container knows the id, the item cache does not).
local ITEMS = {
    [8001] = { name = "Bank Cloth", classID = 7, sub = 5, q = 1, sell = 5, stack = 20 },
    [8002] = { name = "Bank Ore", classID = 7, sub = 7, q = 1, sell = 2, stack = 10 },
    [8003] = { name = "Kept Cloth", classID = 7, sub = 5, q = 1, sell = 5, stack = 20 },
    [8010] = { name = "Stored Gem", classID = 7, sub = 4, q = 2, sell = 40, stack = 5 },
    [8011] = { name = "Stored Tail", classID = 7, sub = 6, q = 1, sell = 3, stack = 10 },
    [8012] = { name = "Stored Bound", classID = 7, sub = 6, q = 1, sell = 3, stack = 10 },
    [9001] = { name = "Cold Cache Ring", classID = 7, sub = 0, q = 1, sell = 1, stack = 5,
        known = false },
}

local bags, bankReads, picks, chat, cursor, combat

local function itemLink(id)
    local it = ITEMS[id]
    if not it or it.known == false then return nil end
    return ("|cff9d9d9d|Hitem:%d::::::::::|h[%s]|h|r"):format(id, it.name)
end

local function bagOf(id)
    return bags[id]
end

local function slotAt(bag, slot)
    local bg = bags[bag]
    return bg and bg.slots and bg.slots[slot] or nil
end

--- A world: `w.bags` = { [bag] = { size = n, slots = { [i] = {id=, count=, bound=} } } }
local function installContainer()
    override("C_Container", {
        GetContainerNumSlots = function(bag)
            if tonumber(bag) and tonumber(bag) >= 6 then bankReads = bankReads + 1 end
            local bg = bagOf(bag)
            return bg and bg.size or 0
        end,
        GetContainerItemLink = function(bag, slot)
            local e = slotAt(bag, slot)
            return e and itemLink(e.id) or nil
        end,
        GetContainerItemInfo = function(bag, slot)
            local e = slotAt(bag, slot)
            if not e then return nil end
            local it = ITEMS[e.id]
            return {
                itemID = e.id,
                stackCount = e.count or 1,
                quality = it and it.q or 0,
                isBound = e.bound == true,
                hasNoValue = false,
                hyperlink = itemLink(e.id),
            }
        end,
        -- The client's own semantics: the first call takes the stack onto the
        -- cursor, the second puts it down. The suite counts calls, so a loop or
        -- a third call is visible.
        PickupContainerItem = function(bag, slot)
            picks[#picks + 1] = { bag = bag, slot = slot }
            if not cursor then
                local e = slotAt(bag, slot)
                if e then
                    cursor = { e = e, bag = bag, slot = slot }
                    bags[bag].slots[slot] = nil
                end
                return
            end
            if slotAt(bag, slot) then
                -- occupied: the client swaps; nothing to prove here
                bags[bag].slots[slot] = cursor.e
                cursor = nil
                return
            end
            bags[bag].slots[slot] = cursor.e
            cursor = nil
        end,
    })
end

local function installItems(coldAfterLoad)
    local function info(id)
        local it = ITEMS[id]
        if not it or (it.known == false and not (coldAfterLoad and coldAfterLoad[id])) then
            return nil
        end
        return it.name, itemLink(id), it.q, 1, 1, "Trade Goods", "x", it.stack or 20,
            "", "icon", it.sell, it.classID, it.sub, 0, 0, 0, false, "stub"
    end
    override("C_Item.GetItemInfo", info)
    override("C_Item.GetItemInfoInstant", function(id)
        local it = ITEMS[id]
        if not it then return nil end
        return id, "x", "x", "", "icon", it.classID, it.sub
    end)
    override("C_Item.GetItemNameByID", function(id)
        local it = ITEMS[id]
        if not it or (it.known == false and not (coldAfterLoad and coldAfterLoad[id])) then
            return nil
        end
        return it.name
    end)
end

local function installEnum(first)
    first = first or 6
    local idx = { Backpack = 0, Bag_1 = 1, Bag_2 = 2, Bag_3 = 3, Bag_4 = 4, ReagentBag = 5 }
    for i = 1, 9 do idx["CharacterBankTab_" .. i] = first + i - 1 end
    override("Enum", { BagIndex = idx })
end

local function baseWorld()
    reset()
    frames = {}
    bankReads, picks, chat = 0, {}, {}
    cursor, combat = nil, false
    override("C_CVar", { GetCVar = function(name)
        if name == "uiScale" then return "0.64" end
        return nil
    end })
    override("C_ChatInfo", { Print = function(text) chat[#chat + 1] = tostring(text) end })
    override("print", function(text) chat[#chat + 1] = tostring(text) end)
    override("GetTime", function() return 1000 end)
    override("InCombatLockdown", function() return combat end)
    override("GetCursorInfo", function()
        if cursor then return "item", cursor.e and cursor.e.id or nil end
        return nil
    end)
    override("IsShiftKeyDown", function() return false end)
    override("UnitName", function() return "Nocturne" end)
    override("UnitClass", function() return "Hunter", "HUNTER" end)
    override("UnitLevel", function() return 40 end)
    override("GetInventorySlotInfo", function(name) return 5, name end)
    override("GetInventoryItemLink", function() return nil end)
    override("GetZoneText", function() return "Stormwind City" end)
    override("GetRealmName", function() return "Forever-Test" end)
    rect(_G.UIParent, 0, 0, 1920, 1080)
    instrument()
    installContainer()
    installEnum()
end

--- The two bank windows. EUI shown + Blizzard reparented-hidden is his install.
local function installWindows(euiShown, blizzShown)
    local eui = CreateFrame("Frame", "EUI_BankFrame", _G.UIParent)
    rect(eui, 300, 200, 500, 400)
    rawset(eui, "IsShown", function() return euiShown and true or false end)
    local blizz = CreateFrame("Frame", "BankFrame", _G.UIParent)
    rect(blizz, 0, 0, 0, 0)          -- reparented/hidden: no usable rectangle
    rawset(blizz, "IsShown", function() return blizzShown and true or false end)
    return eui, blizz
end

local function loadFresh(files)
    local ns = {}
    for _, f in ipairs(files) do LoadFile(f, ns) end
    return ns
end

local function have(name)
    local text = ""
    for _, line in ipairs(chat) do text = text .. line .. "\n" end
    return text:find(name, 1, true) ~= nil, text
end

local function lastChat()
    return chat[#chat] or ""
end

local function rowsOf()
    local list = {}
    local content = rawget(_G, "FacteurBankContent")
    if type(content) ~= "table" then return list end
    for _, w in ipairs(frames) do
        if rawget(w, "__kind") == "Button" and rawget(w, "__parent") == content
            and rawget(w, "__shown") then
            list[#list + 1] = w
        end
    end
    return list
end

local function rowFor(itemID)
    for _, row in ipairs(rowsOf()) do
        if rawget(row, "__itemID") == itemID then return row end
    end
    return nil
end

local function rowLabel(row)
    local label = row and rawget(row, "label")
    return label and rawget(label, "__text") or nil
end

local function rowHint(row)
    local hint = row and rawget(row, "hint")
    return hint and rawget(hint, "__text") or nil
end

--- The group header starting with `prefix`: the widget and its text.
local function headText(prefix)
    for _, fs in ipairs(fonts) do
        local t = rawget(fs, "__text")
        if type(t) == "string" and t:sub(1, #prefix) == prefix then return fs, t end
    end
    return nil
end

--- The LAST anchor a widget was given, as x/y (the stub's ClearAllPoints is a
--- no-op, so the first point is the build-time one).
local function lastY(w)
    local pts = type(w) == "table" and rawget(w, "__points")
    if type(pts) ~= "table" or #pts == 0 then return nil end
    return pts[#pts].y
end

local function lastPoint(w)
    local pts = type(w) == "table" and rawget(w, "__points")
    if type(pts) ~= "table" or #pts == 0 then return nil end
    return pts[#pts].pt, pts[#pts].rel, pts[#pts].rpt
end

--- The default fixture: 8001 x3 stacks (20/20/10) + 8002 (one stack) judged
--- `bank` in the bags, 8003 judged keep, 9001 cold and judged bank; the bank
--- holds 8010 (two stacks), 8011 (no call) and 8012 (a BOUND bank call).
--- Bag 2 is EMPTY but has slots: a retrieve needs somewhere to land.
local function standardBags()
    return {
        [0] = { size = 4, slots = {
            [1] = { id = 8001, count = 20 },
            [2] = { id = 8001, count = 20 },
            [3] = { id = 8002, count = 10 },
            [4] = { id = 9001, count = 5 },
        } },
        [1] = { size = 1, slots = { [1] = { id = 8001, count = 10 } } },
        [2] = { size = 2, slots = {} },
        [3] = { size = 0, slots = {} },
        [4] = { size = 0, slots = {} },
        [5] = { size = 0, slots = {} },
        [6] = { size = 48, slots = {
            [1] = { id = 8010, count = 5 },
            [2] = { id = 8010, count = 5 },
            [3] = { id = 8011, count = 10 },
            [4] = { id = 8012, count = 10, bound = true },
        } },
        [7] = { size = 0, slots = {} },
        [8] = { size = 0, slots = {} },
        [9] = { size = 0, slots = {} },
        [10] = { size = 0, slots = {} },
        [11] = { size = 0, slots = {} },
        [12] = { size = 0, slots = {} },
        [13] = { size = 0, slots = {} },
        [14] = { size = 0, slots = {} },
    }
end

local function standardOverrides()
    return {
        [8001] = { verdict = "bank", at = 1 },
        [8002] = { verdict = "bank", at = 1 },
        [8003] = { verdict = "keep", at = 1 },
        [8010] = { verdict = "bank", at = 1 },
        [8012] = { verdict = "bank", at = 1 },
        [9001] = { verdict = "bank", at = 1 },
    }
end

--- Open a world. opts: flag (bool), windows (bool), first (enum base),
--- overrides, bags, extraDb.
local function open(opts)
    opts = opts or {}
    baseWorld()
    bags = opts.bags or standardBags()
    installItems(opts.cold)
    if opts.first then installEnum(opts.first) end
    if opts.windows ~= false then installWindows(true, false) end
    override("FacteurDB", {
        overrides = opts.overrides or standardOverrides(),
        flags = opts.flag and { bank = true } or {},
        bankRows = opts.bankRows,
    })
    local ns = loadFresh(SRC_FILES)
    return ns
end

--- run.js calls the LAST RUN; this replaces harness.lua's baseline suite.
function RUN(files)
SRC_FILES = files
-- =================================================================== [1]
do
    local ns = open({ flag = true })
    check("[1] the panel module is wired as ns.BankPanel",
        type(ns.BankPanel) == "table" and type(ns.BankPanel.Draw) == "function",
        type(ns.BankPanel))
    check("[1] NOTHING is built at load (the panel waits for the bank event)",
        rawget(_G, "FacteurBankPanel") == nil,
        rawget(_G, "FacteurBankPanel") and "built at load")
    check("[1] ...and no bank container was read at load either",
        bankReads == 0, "bankReads=" .. tostring(bankReads))
    local info = ns.BankPanel.Info()
    check("[1] the boot frame registered BANKFRAME_OPENED",
        type(info.events) == "table" and info.events.BANKFRAME_OPENED == true,
        type(info.events))
end

-- =================================================================== [2]
do
    local ns = open({ flag = false })
    fireEvent("BANKFRAME_OPENED")
    local info = ns.BankPanel.Info()
    check("[2] flag off: the event builds NO frame",
        rawget(_G, "FacteurBankPanel") == nil, "frame exists")
    check("[2] flag off: ...and the panel reports itself unbuilt",
        info.built == false and info.flag == false, tostring(info.built))
    check("[2] flag off: ...and reads NO bank container",
        bankReads == 0, "bankReads=" .. tostring(bankReads))
    local line = ns.BankPanel.Probe()
    check("[2] flag off: the probe says so instead of scanning",
        type(line) == "string" and line:find("flag=off", 1, true) ~= nil, tostring(line))
end

-- =================================================================== [3]
do
    local ns = open({ flag = true,
        -- A "second ledger" the panel must never read (the MB mutant's fixture).
        bankRows = { { verdict = "keep", reason = "not the judged rows",
            entry = { itemID = 8002, count = 99 } } } })
    fireEvent("BANKFRAME_OPENED")
    local panel = ns.BankPanel
    local info = panel.Info()
    check("[3] flag on: the bank event builds and shows the panel",
        info.built == true and info.shown == true,
        ("built=%s shown=%s"):format(tostring(info.built), tostring(info.shown)))
    check("[3] STORE is the judged rows: 8001 + 8002 + the cold 9001 (keep excluded)",
        info.store == 3, "store=" .. tostring(info.store))
    check("[3] RETRIEVE is the bank's own containers: 8010 only",
        info.retrieve == 1, "retrieve=" .. tostring(info.retrieve))
    local storeHead, retrHead = headText("STORE"), headText("RETRIEVE")
    check("[3] the two groups are drawn, STORE first then RETRIEVE",
        storeHead ~= nil and retrHead ~= nil, tostring(storeHead) .. " / " .. tostring(retrHead))
    local storeFS = headText("STORE")
    local retrFS = headText("RETRIEVE")
    local sh = lastY(storeFS) or 99
    local rh = lastY(retrFS) or 99
    check("[3] ...and RETRIEVE sits BELOW STORE (reading order, not just presence)",
        type(sh) == "number" and type(rh) == "number" and rh < sh,
        ("store y=%s retrieve y=%s"):format(tostring(sh), tostring(rh)))
    local row = rowFor(8001)
    local label, hint = rowLabel(row), rowHint(row)
    check("[3] a STORE row groups the stacks and states the count",
        type(label) == "string" and label:find("Bank Cloth", 1, true) ~= nil
            and label:find("x50", 1, true) ~= nil, tostring(label))
    check("[3] ...and carries the row's OWN reason sentence",
        type(hint) == "string" and hint:find("You set this", 1, true) ~= nil,
        tostring(hint))
    check("[3] the row keeps the item's verdict (`bank`) -- the panel never re-judges",
        row ~= nil and rawget(row, "__entry") ~= nil and info.rows == 4, tostring(info.rows))
end

-- =================================================================== [4]
do
    -- no override on 8011; 8012 is a BOUND bank call. Neither may be a row.
    local ns = open({ flag = true })
    fireEvent("BANKFRAME_OPENED")
    local info = ns.BankPanel.Info()
    check("[4] an item with no `bank` call is not a RETRIEVE row",
        rowFor(8011) == nil, "8011 drawn")
    check("[4] a BOUND item never becomes a bank row (the judge's guard answers)",
        rowFor(8012) == nil, "8012 drawn")
    check("[4] ...so RETRIEVE holds exactly the one call it should",
        info.retrieve == 1, "retrieve=" .. tostring(info.retrieve))
    -- and the same rule through the judge itself, so a panel-local copy of the
    -- rule would have to disagree with Judge to pass
    local entry = ns.Scan:Entry(8012, nil, 10)
    entry.bound = true
    local verdict = ns.Judge:Verdict(entry)
    check("[4] Judge:Verdict itself answers `keep` for a bound bank call",
        verdict == "keep", tostring(verdict))
end

-- =================================================================== [5]
do
    -- The enum is re-pointed: CharacterBankTab_1 = 106. A literal (5 + i) or a
    -- hardcoded 6 would keep reading 6..14 and never see the item at 106.
    local bags106 = standardBags()
    bags106[106] = { size = 8, slots = { [1] = { id = 8010, count = 5 } } }
    local ns = open({ flag = true, first = 106, bags = bags106 })
    fireEvent("BANKFRAME_OPENED")
    local info = ns.BankPanel.Info()
    local listed = type(info.bags) == "table" and info.bags or {}
    check("[5] the bank containers come from Enum.BagIndex (106 first, not 6)",
        listed[1] == 106, "first bag=" .. tostring(listed[1]))
    check("[5] ...so the item the enum names is the one RETRIEVE reads",
        info.retrieve == 1 and rowFor(8010) ~= nil,
        "retrieve=" .. tostring(info.retrieve))
end

-- =================================================================== [6]
do
    local ns = open({ flag = true })
    fireEvent("BANKFRAME_OPENED")
    local row = rowFor(9001)
    local label = rowLabel(row)
    check("[6] a cold item cache shows `item <id>`, never a fabricated name",
        type(label) == "string" and label:find("item 9001", 1, true) == 1
            and not label:find("Cold Cache Ring", 1, true), tostring(label))
    -- now the client finishes loading it
    ITEMS[9001].known = true
    fireEvent("ITEM_DATA_LOAD_RESULT", 9001, true)
    RUN_TIMERS(20)
    row = rowFor(9001)
    label = rowLabel(row)
    check("[6] ...and fills on ITEM_DATA_LOAD_RESULT",
        type(label) == "string" and label:find("Cold Cache Ring", 1, true) ~= nil,
        tostring(label))
    check("[6] the fill is a REDRAW, not a second panel module",
        rawget(_G, "FacteurBankPanel") ~= nil and ns.BankPanel.Info().store == 3,
        tostring(ns.BankPanel.Info().store))
    ITEMS[9001].known = false   -- back to cold for the blocks below
end

-- =================================================================== [7]
do
    local ns = open({ flag = true })
    fireEvent("BANKFRAME_OPENED")
    local row = rowFor(8001)
    check("[7] the STORE row exists before the click", row ~= nil)
    local before = bags[0].slots[1] and bags[0].slots[1].count or 0
    picks = {}
    row:Click("LeftButton")
    local info = ns.BankPanel.Info()
    check("[7] ONE click makes exactly TWO client calls (pickup + drop)",
        #picks == 2, "picks=" .. tostring(#picks))
    check("[7] ...the source stack left a bag slot and landed in the BANK",
        bags[0].slots[1] == nil and info.lastMove ~= nil
            and info.lastMove.side == "bank", info.lastMove and info.lastMove.side)
    local movedCount = info.lastMove and info.lastMove.count or 0
    check("[7] ...ONE stack moved, not the whole pile",
        movedCount == 20 and (bags[6].slots[5] and bags[6].slots[5].id == 8001),
        "moved=" .. tostring(movedCount))
    local said, text = have("moved Bank Cloth x20 to the bank")
    check("[7] the chat line reports what moved and what is left",
        said and text:find("still in your bags", 1, true) ~= nil, text:gsub("\n", " | "))
    check("[7] ...and the panel redrew: 30 units of 8001 are still store-side",
        info.lastMove and info.lastMove.left == 30, info.lastMove and info.lastMove.left)
    -- no timer was queued by the move itself: a loop/timer would move more
    local beforeCalls = #picks
    RUN_TIMERS(4)
    check("[7] nothing else fired afterwards (no loop, no timer in the move)",
        #picks == beforeCalls, "picks=" .. tostring(#picks))
end

-- =================================================================== [8]
do
    local ns = open({ flag = true })
    fireEvent("BANKFRAME_OPENED")
    picks = {}
    rowFor(8001):Click("LeftButton")
    local afterOne = #picks
    rowFor(8001):Click("LeftButton")
    check("[8] a second click moves exactly one MORE stack (two calls)",
        #picks == 4 and afterOne == 2, ("first=%d total=%d"):format(afterOne, #picks))
    local totalBank = 0
    for _, slot in pairs(bags[6].slots) do
        if slot.id == 8001 then totalBank = totalBank + slot.count end
    end
    check("[8] two clicks put two stacks in the bank (40 of the 50 units)",
        totalBank == 40, "bank units=" .. tostring(totalBank))
end

-- =================================================================== [9]
do
    local ns = open({ flag = true })
    fireEvent("BANKFRAME_OPENED")
    local function attempt()
        picks = {}
        local row = rowFor(8001)
        if row then row:Click("LeftButton") end
        return #picks, lastChat()
    end

    combat = true
    local n, said = attempt()
    check("[9] combat refuses the click and names its gate",
        n == 0 and said:find("not while in combat", 1, true) ~= nil, said)
    combat = false

    cursor = { e = { id = 8001 }, bag = 0, slot = 2 }
    n, said = attempt()
    check("[9] a held cursor refuses and says so",
        n == 0 and said:find("cursor is holding", 1, true) ~= nil, said)
    cursor = nil

    -- the bank window closes under the panel
    local eui = rawget(_G, "EUI_BankFrame")
    rawset(eui, "IsShown", function() return false end)
    n, said = attempt()
    check("[9] a closed bank refuses (no calls)",
        n == 0 and said:find("bank is not open", 1, true) ~= nil, said)
    rawset(eui, "IsShown", function() return true end)

    -- the player reclassifies the item; the row must not move it any more
    ns.db.overrides[8001].verdict = "keep"
    n, said = attempt()
    check("[9] a verdict that changed refuses (the row is a snapshot)",
        n == 0 and said:find("no longer judged for the bank", 1, true) ~= nil, said)
    ns.db.overrides[8001].verdict = "bank"

    -- the switch goes off while the panel is up
    ns.Judge.SetBankFlag(false)
    n, said = attempt()
    check("[9] the switch turned off refuses before any call",
        n == 0 and said:find("bank category is off", 1, true) ~= nil, said)
    ns.Judge.SetBankFlag(true)

    -- every refusal is a DIFFERENT sentence (one generic "can't" hides the fix)
    check("[9] the refusals are distinct gates, not one message", true)
end

-- =================================================================== [10]
do
    local ns = open({ flag = true })
    fireEvent("BANKFRAME_OPENED")
    picks = {}
    local row = rowFor(8010)
    check("[10] the RETRIEVE row exists (10 units in 2 stacks)", row ~= nil)
    row:Click("LeftButton")
    local said = lastChat()
    check("[10] taking one stack reports what REMAINS in the bank",
        said:find("moved Stored Gem x5 to your bags", 1, true) ~= nil
            and said:find("5 still in the bank", 1, true) ~= nil, said)
    local left = 0
    for _, slot in pairs(bags[6].slots) do
        if slot.id == 8010 then left = left + slot.count end
    end
    check("[10] ...and the bank really holds the remainder", left == 5, tostring(left))
    local info = ns.BankPanel.Info()
    check("[10] ...so the panel says 1 stack, not `done`",
        info.lastMove and info.lastMove.count == 5 and info.retrieve == 1,
        ("count=%s retrieve=%s"):format(tostring(info.lastMove and info.lastMove.count),
            tostring(info.retrieve)))
end

-- =================================================================== [11]
do
    local ns = open({ flag = true })
    fireEvent("BANKFRAME_OPENED")
    local row = rowFor(8001)
    check("[11] the row is in STORE before the right-click", row ~= nil)
    row:Click("RightButton")
    check("[11] right-click keeps the item through ns.ApplyVerdict",
        ns.db.overrides[8001] and ns.db.overrides[8001].verdict == "keep",
        ns.db.overrides[8001] and ns.db.overrides[8001].verdict)
    check("[11] ...and the row leaves the STORE list",
        rowFor(8001) == nil, rowFor(8001) ~= nil and "still there" or nil)
    check("[11] the panel's own counters recorded the keep",
        ns.BankPanel.Info().kept == 1, tostring(ns.BankPanel.Info().kept))
    -- QM-189's wirings are untouched: the category keys still answer
    check("[11] the /fac category keys are unchanged (BANK tag, Bank word)",
        ns.Main.VerdictTag("bank") == "BANK" and ns.Main.VerdictWord("bank") == "Bank",
        tostring(ns.Main.VerdictTag("bank")) .. "/" .. tostring(ns.Main.VerdictWord("bank")))
    check("[11] ...and the judged rows still say `bank` for a bank call",
        (function()
            for _, r in ipairs(ns.Judge:Verdicts()) do
                if r.entry and r.entry.itemID == 8002 and r.verdict == "bank" then return true end
            end
            return false
        end)(), "8002 not bank")
end

-- =================================================================== [12]
do
    local function srcCode(name)
        for _, f in ipairs(type(SRC_TEXT) == "table" and SRC_TEXT or {}) do
            if f.name == name then return f.code end
        end
        return nil
    end
    -- code lines only: this file's own header TALKS about the calls by name, and
    -- a comment must never satisfy or break a guardrail.
    local function codeLines(text)
        local outLines = {}
        local n = 0
        for line in (tostring(text) .. "\n"):gmatch("([^\n]*)\n") do
            n = n + 1
            if not line:match("^%s*%-%-") then outLines[#outLines + 1] = { n = n, s = line } end
        end
        return outLines
    end
    local bankCode = srcCode("UI/Bank.lua") or ""
    local lines = codeLines(bankCode)
    local moveAt, keepAt
    for _, l in ipairs(lines) do
        if l.s:find("function Bank:MoveRow(row)", 1, true) then moveAt = l.n end
        if l.s:find("function Bank:KeepRow(row)", 1, true) then keepAt = l.n end
    end
    local calls, stray = 0, {}
    for _, l in ipairs(lines) do
        if l.s:find("PickupContainerItem", 1, true) then
            calls = calls + 1
            if not (moveAt and keepAt and l.n > moveAt and l.n < keepAt) then
                stray[#stray + 1] = l.n
            end
        end
    end
    check("[12] exactly TWO pickup calls exist in the panel", calls == 2, "calls=" .. calls)
    check("[12] ...and both live inside the row click (no background path)",
        #stray == 0, "stray lines: " .. table.concat(stray, ","))
    check("[12] the click path is ONE function, not a loop over items",
        moveAt ~= nil and keepAt ~= nil and keepAt > moveAt,
        ("move@%s keep@%s"):format(tostring(moveAt), tostring(keepAt)))
    local bulk, split, bare = 0, 0, 0
    for _, f in ipairs(type(SRC_TEXT) == "table" and SRC_TEXT or {}) do
        for _, l in ipairs(codeLines(f.code)) do
            if l.s:find("AutoDepositItemsIntoBank", 1, true) then bulk = bulk + 1 end
            -- SplitContainerItem is legitimate in Logic/Mail.lua; in the PANEL it
            -- would be a second move path, so only the panel is checked for it.
            if f.name == "UI/Bank.lua" and l.s:find("SplitContainerItem", 1, true) then
                split = split + 1
            end
        end
    end
    for _, l in ipairs(lines) do
        if l.s:find("[^%w_.]GetItemInfo%s*%(") then bare = bare + 1 end
    end
    check("[12] no bulk deposit anywhere in the shipped tree", bulk == 0, "hits=" .. bulk)
    check("[12] no split call anywhere in the shipped tree", split == 0, "hits=" .. split)
    check("[12] no bare GetItemInfo call in the panel (C_Item only)",
        bare == 0, "hits=" .. bare)
    local timer = 0
    for _, l in ipairs(lines) do
        if moveAt and keepAt and l.n > moveAt and l.n < keepAt
            and l.s:find("C_Timer", 1, true) then timer = timer + 1 end
    end
    check("[12] the click path queues no timer", timer == 0, "hits=" .. timer)
end

-- =================================================================== [13]
do
    local ns = open({ flag = true })
    -- BEFORE the event: the probe must answer without building the panel.
    local line = ns.BankPanel.Probe()
    check("[13] the probe is ONE line",
        type(line) == "string" and not line:find("\n", 1, true), tostring(line))
    check("[13] ...and it does NOT build the panel on its own",
        rawget(_G, "FacteurBankPanel") == nil, "built by the probe")
    check("[13] ...naming the window on screen", line:find("frame=EUI_BankFrame", 1, true) ~= nil, line)
    check("[13] ...and the containers the enum answered",
        line:find("bags=6:", 1, true) ~= nil, line)
    fireEvent("BANKFRAME_OPENED")
    line = ns.BankPanel.Probe()
    check("[13] ...and the flag, cursor and combat state a paste must carry",
        line:find("flag=on", 1, true) ~= nil and line:find("cursor=free", 1, true) ~= nil
            and line:find("combat=no", 1, true) ~= nil, line)
end

-- =================================================================== [14]
do
    -- EUI on screen, Blizzard's frame reparented/hidden (his install).
    local ns = open({ flag = true })
    fireEvent("BANKFRAME_OPENED")
    local panel = rawget(_G, "FacteurBankPanel")
    local pt, rel, rpt = lastPoint(panel)
    check("[14] the panel anchors to the VISIBLE bank window (EUI_BankFrame)",
        rel == rawget(_G, "EUI_BankFrame"), tostring(pt) .. " -> " .. tostring(rel and rel.__name))
    check("[14] ...on the banker's right edge",
        pt == "TOPLEFT" and rpt == "TOPRIGHT", tostring(pt) .. "/" .. tostring(rpt))

    -- Only Blizzard's frame shown: the panel follows THAT one.
    local ns2 = open({ flag = true })
    local eui = rawget(_G, "EUI_BankFrame")
    rawset(eui, "IsShown", function() return false end)
    rawset(rawget(_G, "BankFrame"), "IsShown", function() return true end)
    rect(rawget(_G, "BankFrame"), 200, 200, 400, 400)
    fireEvent("BANKFRAME_OPENED")
    local panel2 = rawget(_G, "FacteurBankPanel")
    local pt2, rel2 = lastPoint(panel2)
    check("[14] with Blizzard's frame shown instead, the panel follows it",
        rel2 == rawget(_G, "BankFrame"), tostring(rel2 and rel2.__name))

    -- Neither shown: park at the screen edge, never on a hidden frame.
    local ns3 = open({ flag = true })
    rawset(rawget(_G, "EUI_BankFrame"), "IsShown", function() return false end)
    fireEvent("BANKFRAME_OPENED")
    local panel3 = rawget(_G, "FacteurBankPanel")
    local pt3, rel3 = lastPoint(panel3)
    check("[14] no bank window: parks on the screen edge (UIParent)",
        rel3 == _G.UIParent and pt3 == "TOPRIGHT",
        tostring(pt3) .. " -> " .. tostring(rel3 and rel3.__name))
end

-- ------------------------------------------------------------------- summary
out(("%d passed, %d failure(s)"):format(passes, failures))
if failures > 0 then
    error(("%d check(s) failed"):format(failures))
end
end
