-- qm102.lua -- QM-102 evidence: ONE WORD PER ITEM.
--
-- The player's report: "BoP items show as soulbound in my bags but as BoP when
-- the tooltip is triggered from Facteur." The window's reason was hardcoded
-- "Soulbound"; the client's own bind line (which we cannot change) is built
-- from the item's static bindType. The rule: our word must be the client's
-- word for that item -- bindType 1 (binds when picked up) -> "BoP", anything
-- else bound (a worn BoE, the bag flag alone, a nil bindType) -> "Soulbound".
--
--   node run.js <addonDir> harness.lua qm102.lua
--
-- Blocks:
--   [1] Scan keeps the client's raw bindType on the entry for the three
--       fixtures (1 / nil / 2) -- the field the word is chosen from, not just
--       the word it produces.
--   [2] BOTH surfaces in one block: the row the window draws and the tooltip
--       block fired by the real TooltipDataProcessor hook use the same word for
--       each fixture. That is the entire bug.
--   [3] the same word on the un-bagged path (an item link in chat): the
--       tooltip's single-item evaluation goes through Scan:Entry.
--   [4] /fac debug's `use:` line carries bind=<bindType|-> word=<BoP|Soulbound|->
--       so the branch is visible in one paste.
--   [5] the pure rule (Judge.BindWord) and the positive control: only the WORD
--       moved -- every fixture is still keep.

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

-- QM-086: ONE load funnel (harness.lua's LoadFile). It names a file that
-- throws OR that loads and defines no module, and marks the run failed.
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

-- The three bound kinds, plus one item that is never in a bag (the chat-link
-- path). `bind` is the client's 14th GetItemInfo return; FLAG has none at all.
local BOP, FLAG, BOE, HOVER = 50001, 50002, 50003, 50004
local UNBOUND = 50005
local ME = "Demetrius Ironvale"

local INFO = {
    [BOP]   = { name = "Battered BoP Trinket", classID = 15, subclassID = 0,
                equipLoc = "", sell = 4, quality = 1, iLvl = 1, bind = 1 },
    [FLAG]  = { name = "Faded BoE Trinket", classID = 15, subclassID = 0,
                equipLoc = "", sell = 4, quality = 1, iLvl = 1 },
    [BOE]   = { name = "Worn BoE Trinket", classID = 15, subclassID = 0,
                equipLoc = "", sell = 4, quality = 1, iLvl = 1, bind = 2 },
    [HOVER] = { name = "Linked BoP Trinket", classID = 15, subclassID = 0,
                equipLoc = "", sell = 4, quality = 1, iLvl = 1, bind = 1 },
    [UNBOUND] = { name = "Loose Trinket", classID = 15, subclassID = 0,
                equipLoc = "", sell = 4, quality = 1, iLvl = 1, bind = 0 },
}

local function link(id)
    local d = INFO[id]
    return ("|cff9d9d9d|Hitem:%d::::::::::|h[%s]|h|r"):format(id, d and d.name or "?")
end

-- The tooltip hook the addon registers is captured here (a suite has no
-- dispatcher), exactly as tools/harness/tooltip.lua does it.
local tipHook, tipHookCalls = nil, 0
local function plantProcessor()
    tipHook, tipHookCalls = nil, 0
    override("TooltipDataProcessor", {
        AddTooltipPostCall = function(kind, fn)
            tipHookCalls = tipHookCalls + 1
            tipHook = { kind = kind, fn = fn }
        end,
    })
    override("Enum", { TooltipDataType = { Item = 0, Spell = 1 } })
end

--- One bag world: the three bound fixtures in the backpack, all flagged bound
--- by the container. What separates them is the client's bindType.
local function buildWorld(chat)
    local size = 8
    local slots = {
        [1] = { id = BOP, count = 1, bound = true },
        [2] = { id = FLAG, count = 1, bound = true },
        [3] = { id = BOE, count = 1, bound = true },
        [4] = { id = UNBOUND, count = 1, bound = false },
    }
    override("GetTime", function() return 1000 end)
    override("time", function() return 1000 end)
    override("InCombatLockdown", function() return false end)
    override("GetCurrentKeyBoardFocus", function() return nil end)
    override("IsShiftKeyDown", function() return false end)
    override("print", function(...)
        local parts = {}
        for i = 1, select("#", ...) do parts[#parts + 1] = tostring((select(i, ...))) end
        chat[#chat + 1] = table.concat(parts, " ")
    end)
    override("UnitName", function() return ME, nil end)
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
            d.subclassID, d.bind
    end)
    override("C_Item.GetItemInfoInstant", function(id)
        local d = INFO[id]
        if not d then return nil end
        return id, d.class, d.subclass, d.equipLoc or "", "icon", d.classID, d.subclassID
    end)
end

-- A fake tooltip records what the addon draws, the way the client's own
-- fontstrings would (_G<name>TextLeft<i>), so the fire is the real post-call.
local function FakeTip(name)
    local tip = { lines = {}, name = name }
    function tip:GetName() return self.name end
    function tip:GetItem() return self.item, self.link end
    function tip:NumLines() return #self.lines end
    function tip:AddLine(text)
        local n = #self.lines + 1
        self.lines[n] = text
        local fs = { __text = text }
        function fs:GetText() return self.__text end
        function fs:SetText(t) self.__text = t end
        _G[self:GetName() .. "TextLeft" .. n] = fs
        return fs
    end
    return tip
end

local function tipTexts(tip)
    local texts = {}
    for i = 1, tip:NumLines() do
        local fs = _G[tip.name .. "TextLeft" .. i]
        texts[#texts + 1] = fs and fs:GetText() or ""
    end
    return texts
end

local function join(list)
    return table.concat(list, " | ")
end

local function run(files)
    -- ================================================================== 1
    -- Scan keeps the raw bindType. The word is chosen from this field, so a
    -- missing field is the whole defect no matter what the row prints.
    do
        reset()
        plantProcessor()
        buildWorld({})
        local ns = loadFresh(files)
        local entries = {}
        for _, e in ipairs(ns.Scan:All()) do
            if type(e) == "table" and e.itemID then entries[e.itemID] = e end
        end
        local bop, flag, boe = entries[BOP], entries[FLAG], entries[BOE]
        check("[1] the scan keeps the client's bindType 1 on a BoP item",
            bop and bop.bindType == 1,
            bop and tostring(bop.bindType))
        check("[1] ...nil where the client answered no bindType at all",
            flag and flag.bindType == nil and entries[FLAG] ~= nil,
            flag and ("bindType=" .. tostring(flag.bindType)))
        check("[1] ...and 2 on a bound BoE",
            boe and boe.bindType == 2, boe and tostring(boe.bindType))
        -- All three are BOUND by the container flag: bindType is the only fact
        -- that can tell them apart, and it is what the word must follow.
        check("[1] all three fixtures are bound (the flag alone cannot pick the word)",
            bop and bop.bound == true and flag and flag.bound == true
            and boe and boe.bound == true,
            ("%s/%s/%s"):format(tostring(bop and bop.bound),
                tostring(flag and flag.bound), tostring(boe and boe.bound)))
    end

    -- ================================================================== 2
    -- BOTH SURFACES, ONE BLOCK. The row the window draws and the tooltip block
    -- fired by the real hook must carry the same word for every fixture.
    do
        reset()
        plantProcessor()
        buildWorld({})
        local ns = loadFresh(files)
        check("[2] the tooltip hook registered once", tipHookCalls == 1
            and type(tipHook) == "table" and type(tipHook.fn) == "function",
            tipHookCalls .. " calls")
        local ok, rows = pcall(ns.Judge.Verdicts, ns.Judge)
        check("[2] judging the bags does not throw", ok == true, tostring(rows))
        rows = ok and rows or {}
        local function rowOf(id)
            for _, r in ipairs(rows) do
                if type(r) == "table" and type(r.entry) == "table"
                    and r.entry.itemID == id then return r end
            end
        end
        local function hoverBlock(id)
            local tip = FakeTip("QM102Tip")
            tip.item, tip.link = INFO[id].name, link(id)
            tipHook.fn(tip)
            local texts = tipTexts(tip)
            return texts[2] or "", join(texts)
        end

        -- 2a. binds when picked up -> the client's BoP, on both surfaces.
        local a = rowOf(BOP)
        check("[2] the BoP row's word is BoP",
            a and a.verdict == "keep" and a.reason == "BoP",
            a and (tostring(a.verdict) .. "/" .. tostring(a.reason)))
        local aLine, aAll = hoverBlock(BOP)
        check("[2] the tooltip's decision line says BoP too (never Soulbound)",
            has(aLine, "BoP") and not has(aLine, "Soulbound"), aAll)

        -- 2b. bound by the flag, the client answered no bindType -> the safe word.
        local b = rowOf(FLAG)
        check("[2] a flag-only bound item says Soulbound",
            b and b.verdict == "keep" and b.reason == "Soulbound",
            b and (tostring(b.verdict) .. "/" .. tostring(b.reason)))
        local bLine, bAll = hoverBlock(FLAG)
        check("[2] ...and its tooltip agrees (Soulbound, not BoP)",
            has(bLine, "Soulbound") and not has(bLine, "BoP"), bAll)

        -- 2c. a BoE that is now bound: the tooltip shows no BoP line there.
        local c = rowOf(BOE)
        check("[2] a bound BoE says Soulbound, never BoP",
            c and c.verdict == "keep" and c.reason == "Soulbound",
            c and (tostring(c.verdict) .. "/" .. tostring(c.reason)))
        local cLine, cAll = hoverBlock(BOE)
        check("[2] ...and its tooltip never claims BoP",
            has(cLine, "Soulbound") and not has(cLine, "BoP"), cAll)
    end

    -- ================================================================== 3
    -- The un-bagged path: an item link in chat has no cached row, so the
    -- tooltip builds one through Scan.Entry -- which must answer the same word.
    do
        reset()
        plantProcessor()
        buildWorld({})
        local ns = loadFresh(files)
        ns.Judge:Verdicts()
        local entry = ns.Scan:Entry(HOVER, link(HOVER), 1)
        check("[3] Scan.Entry carries bindType for an item that is not in the bags",
            type(entry) == "table" and entry.bindType == 1,
            entry and tostring(entry.bindType))
        local tip = FakeTip("QM102Hover")
        tip.item, tip.link = INFO[HOVER].name, link(HOVER)
        tipHook.fn(tip)
        local texts = tipTexts(tip)
        check("[3] the hovered chat link's tooltip says BoP",
            has(texts[2] or "", "BoP") and not has(texts[2] or "", "Soulbound"),
            join(texts))
    end

    -- ================================================================== 4
    -- /fac debug's `use:` line names the branch: bind=<the client's number|->
    -- and word=<the word the row prints|-> for an unbound item.
    do
        reset()
        plantProcessor()
        buildWorld({})
        local ns = loadFresh(files)
        ns.Judge:Verdicts()
        local function useLineFor(id)
            ns.Main.SelectedIDs = function() return { id } end
            local ok, text = pcall(ns.Debug.Build)
            text = ok and type(text) == "string" and text or ""
            return text:match("use: [^\n]*") or ""
        end
        local l1 = useLineFor(BOP)
        check("[4] the dump's use: line carries bind=1 word=BoP", has(l1, "bind=1 word=BoP"), l1)
        local l2 = useLineFor(FLAG)
        check("[4] ...bind=- (the client answered nothing) word=Soulbound",
            has(l2, "bind=- word=Soulbound"), l2)
        local l3 = useLineFor(BOE)
        check("[4] ...bind=2 word=Soulbound", has(l3, "bind=2 word=Soulbound"), l3)
        -- and the dump answers about an UNBOUND item with no word: the field
        -- must not invent one.
        local l4 = useLineFor(UNBOUND)
        check("[4] an unbound item's use: line carries bind=0 word=- (no bind word to agree on)",
            has(l4, "bind=0 word=-"), l4)
    end

    -- ================================================================== 5
    -- The pure rule and the positive control: only the WORD moved.
    do
        reset()
        plantProcessor()
        buildWorld({})
        local ns = loadFresh(files)
        local word = ns.Judge.BindWord
        check("[5] BindWord is exported by the judge", type(word) == "function")
        if type(word) == "function" then
            check("[5] bindType 1 -> BoP", word({ bindType = 1 }) == "BoP", word({ bindType = 1 }))
            check("[5] bindType 2 -> Soulbound", word({ bindType = 2 }) == "Soulbound",
                word({ bindType = 2 }))
            check("[5] no bindType -> Soulbound", word({}) == "Soulbound", word({}))
        end
        local rows = ns.Judge:Verdicts()
        local function verdictOf(id)
            for _, r in ipairs(rows or {}) do
                if type(r) == "table" and type(r.entry) == "table"
                    and r.entry.itemID == id then return r.verdict end
            end
        end
        check("[5] no verdict moved: all three fixtures are still keep",
            verdictOf(BOP) == "keep" and verdictOf(FLAG) == "keep"
            and verdictOf(BOE) == "keep",
            ("%s/%s/%s"):format(tostring(verdictOf(BOP)), tostring(verdictOf(FLAG)),
                tostring(verdictOf(BOE))))
    end

    out(("qm102: %d PASS, %d FAIL"):format(passes, failures))
    if failures > 0 then error("qm102 suite failures: " .. failures) end
end

RUN = run
