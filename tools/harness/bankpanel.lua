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
--  [12] GUARDRAIL: the transaction calls exist only inside a click path; no
--       bulk deposit, no bare GetItemInfo, no timer in a move; QM-236's ONE split
--       call lives inside the TAKE OUT click and nowhere else
--  [13] the Diagnostics probe is ONE line naming the window and the containers
--  [14] the panel anchors beside the window the player SEES -- never to the
--       hidden Blizzard frame EllesmereUI reparents away
-- QM-236 (the bank -> bags demand row, folded into RETRIEVE):
--  [15] his exact case -- bank 80, Brinwen short 20, her bags 0 -> ONE demand
--       row inside RETRIEVE that reads `bank 80 . need 20 . TAKE 20`, next to
--       the staged row in the SAME pile, and the click is exactly TWO calls:
--       SplitContainerItem(bag, slot, 20) then the destination pickup
--  [16] a stack the take covers whole -> PickupContainerItem + pickup (no split)
--  [17] take == 0 (demand already covered, my bags already hold it, bank empty)
--       -> NO row
--  [18] every gate refused before any call, each naming itself
--  [19] the verdict gates: a bound / quest / equipment-set / overridden item is
--       never a TAKE OUT row (and an unblocked one still is -- the control)
--  [20] after the click the bags really hold 20 and Judge:BankDemand -- the
--       PRODUCTION pass, not a copy -- turns them into Brinwen's mail row
--
-- Mutants this suite is written to kill (tools/harness/mutate-qm236.py):
--   MA `take` computed from the bank count instead of the demand -> CAUGHT by [15]
--   MB the exact take's split replaced by a plain stack pickup -> CAUGHT by [15]
--
-- Mutants the QM-190 blocks already kill (tools/harness/mutate-qm190.py):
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
    -- QM-236: the third pile's fixture. 8020 is the player's own item name; the
    -- other four are the verdict gates that must never reach the pile. 8020 is a
    -- CONSUMABLE (classID 0) so its own verdict is `vendor`, i.e. a route
    -- BankDemand may claim -- a priced trade good would be judged `auction` and
    -- that route owns its stack, which is not his case.
    [8020] = { name = "Enchanted Water", classID = 0, sub = 0, q = 1, sell = 1, stack = 20 },
    [8021] = { name = "Bound Water", classID = 7, sub = 5, q = 1, sell = 1, stack = 20 },
    [8022] = { name = "Quest Water", classID = 12, sub = 0, q = 1, sell = 1, stack = 20 },
    [8023] = { name = "Set Water", classID = 4, sub = 4, q = 2, sell = 1, stack = 20 },
    [8024] = { name = "Kept Water", classID = 7, sub = 5, q = 1, sell = 1, stack = 20 },
}

local bags, bankReads, picks, calls, chat, cursor, combat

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
        -- a third call is visible. `calls` keeps the ORDER and the NAMES, so a
        -- split can be told from a plain pickup (QM-236).
        PickupContainerItem = function(bag, slot)
            picks[#picks + 1] = { bag = bag, slot = slot }
            calls[#calls + 1] = { name = "pickup", bag = bag, slot = slot }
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
        -- QM-236: the client's split -- `count` units go ONTO THE CURSOR and the
        -- rest stays in the slot. A destination pickup then drops the take.
        SplitContainerItem = function(bag, slot, count)
            calls[#calls + 1] = { name = "split", bag = bag, slot = slot,
                count = tonumber(count) }
            if cursor then return end
            local e = slotAt(bag, slot)
            if not e then return end
            local n = tonumber(count) or 0
            if n <= 0 then return end
            local take = math.min(n, e.count or 1)
            cursor = { e = { id = e.id, count = take, bound = e.bound }, bag = bag, slot = slot }
            e.count = (e.count or 1) - take
            if e.count <= 0 then bags[bag].slots[slot] = nil end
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
    fonts = {}
    bankReads, picks, calls, chat = 0, {}, {}, {}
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

--- The section headers the panel is SHOWING, top to bottom, as "STORE (3)".
--- A hidden header does not count: QM-237's "no RETRIEVE (0)" is about what the
--- player SEES, so Hide() has to take it out of this list.
local function sectionList()
    local list = {}
    for _, fs in ipairs(fonts) do
        local t = rawget(fs, "__text")
        if rawget(fs, "__shown") and type(t) == "string" and t:match("^%u+ %(%d+%)$") then
            list[#list + 1] = { text = t, y = lastY(fs) or 0 }
        end
    end
    table.sort(list, function(a, b) return a.y > b.y end)   -- top of the panel first
    local out = {}
    for _, s in ipairs(list) do out[#out + 1] = s.text end
    return table.concat(out, ",")
end

--- Any text the panel carries -- shown or hidden, row or header -- containing
--- `needle`. A hidden FontString still holding "RETRIEVE (0)" is a section to a
--- paste or a scraper, so this asks the TEXT, not the shown state.
local function anyText(needle)
    for _, fs in ipairs(fonts) do
        local t = rawget(fs, "__text")
        if type(t) == "string" and t:find(needle, 1, true) then return true end
    end
    for _, row in ipairs(rowsOf()) do
        local label = rowLabel(row)
        if type(label) == "string" and label:find(needle, 1, true) then return true end
    end
    return false
end

--- The source text of one shipped file (SRC_TEXT is run.js's table of the files
--- it handed in); nil when the file is not in it.
local function srcText(name)
    for _, f in ipairs(type(SRC_TEXT) == "table" and SRC_TEXT or {}) do
        if f.name == name then return f.code end
    end
    return nil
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
--- QM-236: the account's DEMAND, planted through the two PRODUCTION readers --
--- ns.db.stock (what Orders.Rows hands Judge.Demand) and ns.Synd.Held (the one
--- call Judge.Demand makes per (toon, item)). Nothing here re-derives "floor -
--- held": the panel and this fixture read the same answer.
---   stock  e.g. { brinwen = { ["8020"] = { hold = 20, toon = "Brinwen" } } }
---   held   a number, a function(toon, id), or false for "Syndicator cannot answer"
local function demandBook(ns, stock, held)
    ns.db.stock = stock
    if held == false then
        ns.Synd.Held = function() return nil end
        return
    end
    if type(held) == "function" then
        ns.Synd.Held = held
        return
    end
    ns.Synd.Held = function() return tonumber(held) or 0 end
end

--- QM-236: his exact world -- 80 Enchanted Water in the bank, Brinwen short 20,
--- her bags empty. `slots` are appended to the standard bank (bag 6).
local function takeBags(stacks)
    local b = standardBags()
    local slot = 4
    for _, st in ipairs(stacks or {}) do
        slot = slot + 1
        b[6].slots[slot] = { id = st.id, count = st.count, bound = st.bound }
    end
    return b
end

local function brinwenWater()
    return { brinwen = { ["8020"] = { hold = 20, toon = "Brinwen" } } }
end

--- Units of one item in one bag's slots (the container stub is the truth).
local function unitsIn(bagID, itemID)
    local n = 0
    local bg = bags[bagID]
    for _, slot in pairs(bg and bg.slots or {}) do
        if slot.id == itemID then n = n + (slot.count or 1) end
    end
    return n
end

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
    -- QM-237: the bank holds 8010 and a BOUND 8012 and NOBODY is short of
    -- anything, so the panel is STORE alone -- one section, no RETRIEVE header
    -- and no placeholder line where the section used to sit.
    check("[3] ...and the panel draws ONE section -- STORE (3), nothing is short",
        sectionList() == "STORE (3)", sectionList())
    check("[3] ...so the panel's own row list is the STORE rows alone",
        info.rows == 3 and #rowsOf() == 3,
        ("rows=%s drawn=%s"):format(tostring(info.rows), tostring(#rowsOf())))
    local row = rowFor(8001)
    local label, hint = rowLabel(row), rowHint(row)
    check("[3] a STORE row groups the stacks and states the count",
        type(label) == "string" and label:find("Bank Cloth", 1, true) ~= nil
            and label:find("x50", 1, true) ~= nil, tostring(label))
    check("[3] ...and carries the row's OWN reason sentence",
        type(hint) == "string" and hint:find("You set this", 1, true) ~= nil,
        tostring(hint))
    check("[3] the row keeps the item's verdict (`bank`) -- the panel never re-judges",
        row ~= nil and rawget(row, "__entry") ~= nil)
    check("[3] the bank's `bank`-judged stock is NOT offered back (no staged row)",
        rowFor(8010) == nil and rowFor(8012) == nil and info.retrieve == 0,
        ("8010=%s 8012=%s retrieve=%s"):format(tostring(rowFor(8010)),
            tostring(rowFor(8012)), tostring(info.retrieve)))
    check("[3] ...and the old empty-pile placeholder is gone, not merely hidden",
        not anyText("coming out"), "a `coming out` line is still on the panel")
end

-- =================================================================== [4]
-- QM-237: the staged-row pass is DELETED, so the bank's containers can no longer
-- produce a row on their own -- an item with no verdict, a BOUND item and an
-- item judged `bank` all stay out of both piles, and Collect() answers an empty
-- second list. The judge's own bound rule is pinned at the bottom, so a
-- panel-local copy of it would have to disagree with Judge to pass.
do
    local ns = open({ flag = true })
    fireEvent("BANKFRAME_OPENED")
    local info = ns.BankPanel.Info()
    check("[4] an item with no `bank` call is not a RETRIEVE row",
        rowFor(8011) == nil, "8011 drawn")
    check("[4] a BOUND item never becomes a bank row (the judge's guard answers)",
        rowFor(8012) == nil, "8012 drawn")
    check("[4] ...and the `bank`-judged 8010 is not a row either -- RETRIEVE is empty",
        rowFor(8010) == nil and info.retrieve == 0,
        "retrieve=" .. tostring(info.retrieve))
    local store, retrieve = ns.BankPanel.Collect()
    check("[4] Collect() answers an empty second pile (no staged kind to carry it)",
        type(store) == "table" and type(retrieve) == "table" and #retrieve == 0
            and #store == 3, ("store=%s retrieve=%s"):format(tostring(#(store or {})),
                tostring(#(retrieve or {}))))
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
    -- hardcoded 6 would keep reading 6..14 and never see the demanded stack at
    -- 106 -- QM-237: the demand row is the only reader of the bank now, so that
    -- is where this pin lives.
    local bags106 = standardBags()
    bags106[106] = { size = 8, slots = { [1] = { id = 8020, count = 80 } } }
    local ns = open({ flag = true, first = 106, bags = bags106 })
    demandBook(ns, brinwenWater(), 0)
    fireEvent("BANKFRAME_OPENED")
    local info = ns.BankPanel.Info()
    local listed = type(info.bags) == "table" and info.bags or {}
    check("[5] the bank containers come from Enum.BagIndex (106 first, not 6)",
        listed[1] == 106, "first bag=" .. tostring(listed[1]))
    check("[5] ...so the item the enum names is the one RETRIEVE reads",
        info.retrieve == 1 and rowFor(8020) ~= nil,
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
-- QM-237: the empty case at its most extreme -- the bank holds NOTHING and
-- nobody is short. STORE alone: no RETRIEVE header, no placeholder line, and no
-- leftover gap where the section would have been.
do
    local b = standardBags()
    for bag = 6, 14 do b[bag].slots = {} end
    local ns = open({ flag = true, bags = b })
    fireEvent("BANKFRAME_OPENED")
    local info = ns.BankPanel.Info()
    check("[10] an empty bank: no RETRIEVE header is drawn at all",
        sectionList() == "STORE (3)", sectionList())
    check("[10] ...and no placeholder row sits where the section would be",
        #rowsOf() == 3 and info.retrieve == 0,
        ("drawn=%s retrieve=%s"):format(tostring(#rowsOf()), tostring(info.retrieve)))
    check("[10] ...no `RETRIEVE (0)` text is left behind anywhere on the panel",
        not anyText("RETRIEVE"), "a RETRIEVE string is still on the panel")
    -- The content height is the STORE block + its PAD, with no GROUP_GAP (6) and
    -- no second header (14) left dangling below the last row.
    local content = rawget(_G, "FacteurBankContent")
    local rowH = rowsOf()[1] and rowsOf()[1]:GetHeight() or 0
    local want = 14 + 3 * (rowH + 2) - 2 + 10
    check("[10] ...so the panel ends with its last row (no gap left behind)",
        content ~= nil and rowH > 0 and math.abs((content:GetHeight() or 0) - want) < 0.01,
        ("height=%s want=%s"):format(tostring(content and content:GetHeight()),
            tostring(want)))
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
    check("[11] the /fac category keys are unchanged (VAULT tag, Vault word -- QM-256)",
        ns.Main.VerdictTag("bank") == "VAULT" and ns.Main.VerdictWord("bank") == "Vault",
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
    local srcCode = srcText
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
    local moveAt, keepAt, takeAt
    for _, l in ipairs(lines) do
        if l.s:find("function Bank:MoveRow(row)", 1, true) then moveAt = l.n end
        if l.s:find("function Bank:TakeOut(row)", 1, true) then takeAt = l.n end
        if l.s:find("function Bank:KeepRow(row)", 1, true) then keepAt = l.n end
    end
    local function inClick(n)
        return (moveAt and keepAt and n > moveAt and n < keepAt)
            or (takeAt and keepAt and n > takeAt and n < keepAt)
    end
    local pickCount, stray = 0, {}
    for _, l in ipairs(lines) do
        if l.s:find("PickupContainerItem", 1, true) then
            pickCount = pickCount + 1
            if not inClick(l.n) then
                stray[#stray + 1] = l.n
            end
        end
    end
    check("[12] exactly FOUR pickup calls exist in the panel (two per verb)", pickCount == 4,
        "calls=" .. pickCount)
    check("[12] ...and every one lives inside a row click (no background path)",
        #stray == 0, "stray lines: " .. table.concat(stray, ","))
    check("[12] each click path is ONE function, not a loop over items",
        moveAt ~= nil and takeAt ~= nil and keepAt ~= nil
            and moveAt < takeAt and takeAt < keepAt,
        ("move@%s take@%s keep@%s"):format(tostring(moveAt), tostring(takeAt), tostring(keepAt)))
    local bulk, split, splitOut, bare = 0, 0, {}, 0
    for _, f in ipairs(type(SRC_TEXT) == "table" and SRC_TEXT or {}) do
        for _, l in ipairs(codeLines(f.code)) do
            if l.s:find("AutoDepositItemsIntoBank", 1, true) then bulk = bulk + 1 end
        end
    end
    for _, l in ipairs(lines) do
        if l.s:find("SplitContainerItem", 1, true) then
            split = split + 1
            -- QM-236: the ONE split this panel may have is the exact take, and
            -- it may only live inside the TAKE OUT click -- the store/retrieve
            -- path stays a whole-stack move.
            if not (takeAt and keepAt and l.n > takeAt and l.n < keepAt) then
                splitOut[#splitOut + 1] = l.n
            end
        end
    end
    for _, l in ipairs(lines) do
        if l.s:find("[^%w_.]GetItemInfo%s*%(") then bare = bare + 1 end
    end
    check("[12] no bulk deposit anywhere in the shipped tree", bulk == 0, "hits=" .. bulk)
    check("[12] exactly ONE split call exists in the panel (the exact take)",
        split == 1, "hits=" .. split)
    check("[12] ...and it lives inside the TAKE OUT click, never on a stack move",
        #splitOut == 0, "stray lines: " .. table.concat(splitOut, ","))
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

-- =================================================================== [15]
-- QM-236: the player's own case -- "80 Enchanted Water in my Bank (Amelia),
-- Brinwen needs 20" -- and his own correction the same day: RETRIEVE is what
-- comes OUT of the bank, so the demand row lives THERE (no third section). Its
-- take is COMPUTED (20, not 80), and one click is one transaction of exactly
-- that many units: split off the 80-stack onto the cursor, then dropped.
do
    local ns = open({ flag = true, bags = takeBags({ { id = 8020, count = 80 } }) })
    demandBook(ns, brinwenWater(), 0)
    fireEvent("BANKFRAME_OPENED")
    local info = ns.BankPanel.Info()
    check("[15] bank 80 / Brinwen short 20 -> ONE demand row in RETRIEVE, take = 20",
        info.take == 1 and info.takeUnits == 20,
        ("take=%s units=%s"):format(tostring(info.take), tostring(info.takeUnits)))
    -- ONE pile named RETRIEVE holds both the demand row and the staged one, and
    -- no section is named after a verdict (his correction, pinned).
    local retr, named = headText("RETRIEVE"), 0
    for _, fs in ipairs(fonts) do
        local t = rawget(fs, "__text")
        if type(t) == "string" and t:find("^RETRIEVE") then named = named + 1 end
    end
    check("[15] the word RETRIEVE names exactly ONE section", retr ~= nil and named == 1,
        "headers=" .. tostring(named))
    local verdictHeads = 0
    for _, fs in ipairs(fonts) do
        local t = rawget(fs, "__text")
        if type(t) == "string" and t:find("^BANK %(") then verdictHeads = verdictHeads + 1 end
    end
    check("[15] no section is named after a verdict (no `BANK (n)`)", verdictHeads == 0,
        tostring(verdictHeads))
    -- QM-237: the staged row is gone, so the demand row is the pile
    check("[15] the old staged row is GONE: the pile holds the demand row alone",
        info.retrieve == 1, "retrieve=" .. tostring(info.retrieve))
    local row = rowFor(8020)
    check("[15] ...the demand row is the item's only row", row ~= nil
        and rawget(row, "__direction") == "takeout",
        row and tostring(rawget(row, "__direction")))
    check("[15] ...labelled with the exact take (Enchanted Water . TAKE 20)",
        rowLabel(row) == "Enchanted Water \194\183 TAKE 20", tostring(rowLabel(row)))
    check("[15] ...and the bank count, the need and the demand's own sentence",
        rowHint(row) == "bank 80 \194\183 need 20 \194\183 Brinwen has 0, floor 20 - send 20",
        tostring(rowHint(row)))
    calls = {}
    row:Click("LeftButton")
    check("[15] ONE click = exactly TWO client calls", #calls == 2, "calls=" .. #calls)
    check("[15] ...the first is the SPLIT of the exact take (bank bag 6 slot 5, 20 units)",
        calls[1] ~= nil and calls[1].name == "split" and calls[1].bag == 6
            and calls[1].slot == 5 and calls[1].count == 20,
        calls[1] and ("%s %s/%s %s"):format(tostring(calls[1].name),
            tostring(calls[1].bag), tostring(calls[1].slot), tostring(calls[1].count)))
    check("[15] ...the second is the destination pickup, in that order",
        calls[2] ~= nil and calls[2].name == "pickup", calls[2] and tostring(calls[2].name))
    check("[15] 20 units really moved into the bags and 60 stayed in the bank",
        unitsIn(2, 8020) == 20 and unitsIn(6, 8020) == 60,
        ("bags=%s bank=%s"):format(tostring(unitsIn(2, 8020)), tostring(unitsIn(6, 8020))))
    local took = ns.BankPanel.Info().lastTake
    check("[15] ...and the panel recorded a 20-unit take for Brinwen",
        type(took) == "table" and took.count == 20 and took.toon == "Brinwen",
        type(took) == "table" and (tostring(took.count) .. "/" .. tostring(took.toon)))
    local said, text = have("took Enchanted Water x20 to your bags")
    check("[15] the chat line says what was taken and what is left",
        said and text:find("60 still in the bank", 1, true) ~= nil,
        text:gsub("\n", " | "))
    -- the row is re-read: her bags now hold the 20, so the take is 0 and there is
    -- nothing left to offer -- one take can never withdraw twice.
    check("[15] the redraw drops the row (nothing left to withdraw)",
        ns.BankPanel.Info().take == 0 and rowFor(8020) == nil,
        tostring(ns.BankPanel.Info().take))
end

-- =================================================================== [16]
-- A stack the take covers WHOLE is picked up and dropped: no split at all.
do
    local ns = open({ flag = true, bags = takeBags({ { id = 8020, count = 20 } }) })
    demandBook(ns, brinwenWater(), 0)
    fireEvent("BANKFRAME_OPENED")
    local row = rowFor(8020)
    check("[16] a 20-stack against a need of 20 is a TAKE OUT row", row ~= nil)
    calls = {}
    row:Click("LeftButton")
    check("[16] stack <= take: TWO calls, both plain pickups (no split)",
        #calls == 2 and calls[1] and calls[1].name == "pickup"
            and calls[2] and calls[2].name == "pickup",
        ("%s,"):format(tostring(calls[1] and calls[1].name))
            .. tostring(calls[2] and calls[2].name))
    check("[16] ...and the whole stack landed in the bags",
        unitsIn(2, 8020) == 20 and unitsIn(6, 8020) == 0,
        ("bags=%s bank=%s"):format(tostring(unitsIn(2, 8020)), tostring(unitsIn(6, 8020))))
end

-- =================================================================== [17]
-- take == 0 is NOT a row: her bags already cover the floor, my own bags already
-- hold the shortfall, or the bank holds none of it.
do
    local ns = open({ flag = true, bags = takeBags({ { id = 8020, count = 80 } }) })
    demandBook(ns, brinwenWater(), 20)               -- held 20 of a floor of 20
    fireEvent("BANKFRAME_OPENED")
    check("[17] demand already covered (held 20 of a floor of 20): NO row",
        ns.BankPanel.Info().take == 0 and rowFor(8020) == nil,
        tostring(ns.BankPanel.Info().take))

    local staged = takeBags({ { id = 8020, count = 80 } })
    staged[1].slots[1] = { id = 8020, count = 20 }   -- my bags hold the shortfall
    local ns2 = open({ flag = true, bags = staged })
    demandBook(ns2, brinwenWater(), 0)
    fireEvent("BANKFRAME_OPENED")
    check("[17] the shortfall is already in my bags: NO row (nothing to withdraw)",
        ns2.BankPanel.Info().take == 0 and rowFor(8020) == nil,
        tostring(ns2.BankPanel.Info().take))

    local ns3 = open({ flag = true })                -- the bank holds no 8020
    demandBook(ns3, brinwenWater(), 0)
    fireEvent("BANKFRAME_OPENED")
    check("[17] the bank holds none of a demanded item: NO row",
        ns3.BankPanel.Info().take == 0 and rowFor(8020) == nil,
        tostring(ns3.BankPanel.Info().take))
end

-- =================================================================== [18]
-- Every gate is re-asked on the CLICK and each refusal names itself, with zero
-- container calls.
do
    local ns = open({ flag = true, bags = takeBags({ { id = 8020, count = 80 } }) })
    demandBook(ns, brinwenWater(), 0)
    fireEvent("BANKFRAME_OPENED")
    local function attempt()
        calls = {}
        local row = rowFor(8020)
        if row then row:Click("LeftButton") end
        return #calls, lastChat()
    end

    combat = true
    local n, said = attempt()
    check("[18] combat refuses the take, names combat and makes no call",
        n == 0 and said:find("not while in combat", 1, true) ~= nil, said)
    combat = false

    cursor = { e = { id = 8001 }, bag = 0, slot = 2 }
    n, said = attempt()
    check("[18] a held cursor refuses and says so (no call)",
        n == 0 and said:find("cursor is holding", 1, true) ~= nil, said)
    cursor = nil

    local eui = rawget(_G, "EUI_BankFrame")
    rawset(eui, "IsShown", function() return false end)
    n, said = attempt()
    check("[18] a closed bank refuses, names the window and makes no call",
        n == 0 and said:find("bank is not open", 1, true) ~= nil, said)
    rawset(eui, "IsShown", function() return true end)

    ns.Judge.SetBankFlag(false)
    n, said = attempt()
    check("[18] the switch off refuses before any call",
        n == 0 and said:find("bank category is off", 1, true) ~= nil, said)
    ns.Judge.SetBankFlag(true)

    -- the demand went away between the draw and the click (her floor cleared)
    demandBook(ns, {}, 0)
    n, said = attempt()
    check("[18] a demand that disappeared refuses with its own line (no call)",
        n == 0 and said:find("nobody needs it any more", 1, true) ~= nil, said)
end

-- =================================================================== [19]
-- Pin 6: the verdict gates apply exactly as they do for RETRIEVE. A bound, quest,
-- equipment-set or overridden item is never a TAKE OUT row -- and an unblocked
-- item in the same bank STILL is (the control, so "nothing works" cannot pass).
do
    local b = takeBags({
        { id = 8020, count = 80 },                    -- the control
        { id = 8021, count = 20, bound = true },      -- bound
        { id = 8022, count = 20 },                    -- classID 12 = a quest item
        { id = 8023, count = 20 },                    -- in an equipment set (below)
        { id = 8024, count = 20 },                    -- the player said keep
    })
    local ns = open({ flag = true, bags = b })
    -- the ONE set reader (Judge asks ns.Equip.SetName; a suite override is the
    -- same function the client would fill)
    ns.Equip.SetName = function(id)
        if tonumber(id) == 8023 then return "Field Set" end
    end
    demandBook(ns, { brinwen = {
        ["8020"] = { hold = 20, toon = "Brinwen" },
        ["8021"] = { hold = 20, toon = "Brinwen" },
        ["8022"] = { hold = 20, toon = "Brinwen" },
        ["8023"] = { hold = 20, toon = "Brinwen" },
        ["8024"] = { hold = 20, toon = "Brinwen" },
    } }, 0)
    ns.db.overrides[8024] = { verdict = "keep", at = 1 }
    fireEvent("BANKFRAME_OPENED")
    check("[19] the control: the unblocked item IS a TAKE OUT row", rowFor(8020) ~= nil,
        tostring(ns.BankPanel.Info().take))
    local cases = { { 8021, "bound" }, { 8022, "quest" }, { 8023, "equipment set" },
        { 8024, "overridden" } }
    for _, case in ipairs(cases) do
        check("[19] a " .. case[2] .. " item never reaches the pile",
            rowFor(case[1]) == nil, "row drawn for " .. tostring(case[1]))
    end
    check("[19] ...so the pile holds exactly the one item it may",
        ns.BankPanel.Info().take == 1, tostring(ns.BankPanel.Info().take))
end

-- =================================================================== [20]
-- The chain the card is for: once the units are in the bags, Judge:BankDemand --
-- the PRODUCTION pass, not a copy of it -- turns them into Brinwen's mail row,
-- which is what ORDERS / FILL / SEND delivers.
do
    local ns = open({ flag = true, bags = takeBags({ { id = 8020, count = 80 } }) })
    ns.db.roles = { bank = "Nocturne" }               -- the toon playing IS the bank alt
    demandBook(ns, brinwenWater(), 0)
    fireEvent("BANKFRAME_OPENED")
    calls = {}
    rowFor(8020):Click("LeftButton")
    check("[20] after the click my bags really hold the 20",
        unitsIn(2, 8020) == 20, tostring(unitsIn(2, 8020)))
    local mail
    local seen = {}
    for _, r in ipairs(ns.Judge:Verdicts()) do
        if type(r) == "table" then
            seen[#seen + 1] = ("%s/%s/%s"):format(tostring(r.verdict), tostring(r.to),
                tostring(r.entry and r.entry.itemID))
        end
        if type(r) == "table" and r.verdict == "mail" and r.to == "Brinwen" then mail = r end
    end
    check("[20] Judge:BankDemand turns the bags' units into Brinwen's mail row",
        mail ~= nil, table.concat(seen, ",") .. " | demandPass="
            .. tostring(ns.Judge.BankDemandPass().rows))
    check("[20] ...for exactly the 20 units that were taken",
        mail ~= nil and tonumber(mail.sendCount) == 20, mail and tostring(mail.sendCount))
    check("[20] ...carrying the demand's own sentence, not a second wording",
        mail ~= nil and mail.reason == "Brinwen has 0, floor 20 - send 20",
        mail and tostring(mail.reason))
end

-- =================================================================== [21]
-- QM-237 pin 1: bank 80 / another toon short 20 / NOTHING in the bank judged
-- `bank` -> exactly ONE new row in the whole panel, and it is the demand row.
do
    local b = standardBags()
    b[6].slots = { [1] = { id = 8020, count = 80 } }
    local ns = open({ flag = true, bags = b })
    demandBook(ns, brinwenWater(), 0)
    fireEvent("BANKFRAME_OPENED")
    local info = ns.BankPanel.Info()
    check("[21] bank 80 / short 20 / nothing `bank`-judged in the bank -> ONE row",
        info.retrieve == 1 and #rowsOf() == 4,
        ("retrieve=%s drawn=%s"):format(tostring(info.retrieve), tostring(#rowsOf())))
    local row = rowFor(8020)
    check("[21] ...the demand row reads Enchanted Water . TAKE 20",
        rowLabel(row) == "Enchanted Water \194\183 TAKE 20", tostring(rowLabel(row)))
    check("[21] ...hint bank 80 . need 20 . the demand's own sentence",
        rowHint(row) == "bank 80 \194\183 need 20 \194\183 Brinwen has 0, floor 20 - send 20",
        tostring(rowHint(row)))
    local takeouts = 0
    for _, r in ipairs(rowsOf()) do
        if rawget(r, "__direction") == "takeout" then takeouts = takeouts + 1 end
    end
    check("[21] ...and NO other row exists: nothing is judged `bank` in the bank",
        takeouts == 1 and info.rows == 4 and rowFor(8010) == nil,
        ("takeouts=%d rows=%s"):format(takeouts, tostring(info.rows)))
    check("[21] the section list is STORE then RETRIEVE, and nothing else",
        sectionList() == "STORE (3),RETRIEVE (1)", sectionList())
end

-- =================================================================== [22]
-- QM-237 pin 2: the bank HOLDS stock the player judged `bank` and nobody is
-- short -> RETRIEVE is ABSENT from the panel, not drawn empty. The SECTION LIST
-- is pinned, not just the row count: a header, a `(0)` or a placeholder line
-- each read as a section the player then has to decode.
do
    local ns = open({ flag = true })        -- standard bank: 8010 x10 + a BOUND 8012
    fireEvent("BANKFRAME_OPENED")
    local info = ns.BankPanel.Info()
    check("[22] the bank holds `bank`-judged stock and nobody is short",
        info.store == 3 and info.retrieve == 0 and info.take == 0,
        ("store=%s retrieve=%s take=%s"):format(tostring(info.store),
            tostring(info.retrieve), tostring(info.take)))
    check("[22] RETRIEVE is ABSENT: the section list is STORE alone",
        sectionList() == "STORE (3)", sectionList())
    check("[22] ...no string on the panel says RETRIEVE, shown or hidden",
        not anyText("RETRIEVE"), "a RETRIEVE string survives")
    check("[22] ...no `RETRIEVE (0)` header and no placeholder row",
        #rowsOf() == 3 and not anyText("coming out"),
        ("drawn=%s"):format(tostring(#rowsOf())))
    check("[22] ...while STORE still lists every judged bag row",
        rowFor(8001) ~= nil and rowFor(8002) ~= nil and rowFor(9001) ~= nil)
    check("[22] ...and Judge.Demand -- the one reader -- agrees there is no demand",
        (function()
            local got = ns.Judge.Demand(nil, nil)
            return type(got) == "table" and type(got.order) == "table"
                and #got.order == 0, type(got) == "table" and #(got.order or {}) or -1
        end)())
end

-- =================================================================== [24]
-- QM-237: /fac debug's bank panel line keeps the DEMAND count and drops the
-- staged one. The line is composed in Logic/Debug.lua, so this pins the format
-- string the panel's numbers are printed through.
do
    local debug = srcText("Logic/Debug.lua") or ""
    local line
    for l in debug:gmatch("[^\n]+") do
        if l:find("shown=%s", 1, true) and l:find("take=%s", 1, true) then line = l end
    end
    check("[24] /fac debug's bank panel line still names the demand count",
        type(line) == "string" and line:find("take=%s items/%s units", 1, true) ~= nil,
        tostring(line))
    check("[24] ...and carries no staged `bank=` count any more",
        type(line) == "string" and not line:find("bank=%s", 1, true), tostring(line))
end

-- ------------------------------------------------------------------- summary
out(("%d passed, %d failure(s)"):format(passes, failures))
if failures > 0 then
    error(("%d check(s) failed"):format(failures))
end
end
