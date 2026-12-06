-- refresh.lua -- QM-052 evidence: REFRESH must actually RE-JUDGE, and the
-- paint must follow the verdict.
-- The player's report: with the window open, REFRESH changed nothing -- the
-- row kept its old chip and reason after the world that produced them moved
-- (here: a price source filling in).
--
-- This suite drives the PLAYER path, not the module function: it builds the
-- real window, clicks the real REFRESH button (and runs /fac rescan), and
-- reads what the pooled row widgets actually say afterwards. Then it proves
-- the three ways that can regress (mutate-refresh.py):
--   M1  Refresh() draws without judging      -> the data never moves
--   M2  Judge:Verdicts() memoises            -> the second pass returns pass 1
--   M3  the chip is painted only at creation -> the data moves, the paint does not
--
-- Run after harness.lua (it replaces RUN, so it runs on its own):
--   cd tools/harness && node run.js <addonDir> harness.lua refresh.lua
--
-- Blocks:
--   [1] the JUDGE is fresh: Silent Cloth flips look -> auction when a price
--       source fills in, a mail row flips mail -> auction, and the row whose
--       world did not move stays exactly where it was.
--   [2] the BUTTON: clicking REFRESH repaints the chip and the reason, and
--       prints one line -- rows=3 changed=2 repainted=2.
--   [3] a second click on an unchanged world prints changed=0 and NO paint
--       hint (changed=0 is correct, not a failure).
--   [4] /fac rescan ends in the same function and reports the same way.
--   [5] the AUTOMATIC path stays silent (OnShow / BAG_UPDATE) while still
--       repainting -- silence must not be bought by skipping the work.
--
-- Fixture: a ROGUE carries
--   2592 Silk Cloth      trade good, 20 x 1s50c  -> look  (no price)
--   41002 Heavy Plate Vest  plate, unbound, 0c   -> mail bank alt (no price)
--   1234 Battered Trinket   bound trinket        -> keep, never moves
-- Pass 1: no Crafter's Journal scan and no Auctionator -> no price.
-- Pass 2: a CJ scan prices both sellable items -> auction (to the bank alt).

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

local CLOTH, VEST, TRINKET = 2592, 41002, 1234
local ME, BANK = "Demetrius Ironvale", "Coppergate"
local NOW = 1795821523
local UNIT_CLOTH, UNIT_VEST = 2000, 5000   -- 20s / 50s a piece

-- `sell` is the VENDOR price of one piece. The vest is 0 on purpose: a
-- gear item nobody buys is the bank-alt mail row, the one that flips to AH.
local ITEMS = {
    [CLOTH] = { name = "Silk Cloth", classID = 7, sub = 5, ilvl = 1, q = 1, sell = 150, stack = 20 },
    [VEST] = { name = "Heavy Plate Vest", classID = 4, sub = 4, ilvl = 12, q = 2, sell = 0,
        equip = "INVTYPE_CHEST" },
    [TRINKET] = { name = "Battered Trinket", classID = 15, sub = 0, ilvl = 1, q = 1, sell = 4, bind = 1 },
}
local CONTENTS = { [0] = { CLOTH, VEST, TRINKET } }

local function link(id)
    return ("|cff9d9d9d|Hitem:%d::::::::::|h[%s]|h|r"):format(id, ITEMS[id].name)
end

local chat = {}
local function installBags()
    override("C_Container", {
        GetContainerNumSlots = function(b) return b == 0 and #CONTENTS[0] or 0 end,
        GetContainerNumFreeSlots = function() return 0, 0 end,
        GetContainerItemLink = function(b, s)
            local id = b == 0 and CONTENTS[0][s]
            return id and link(id) or nil
        end,
        GetContainerItemInfo = function(b, s)
            local id = b == 0 and CONTENTS[0][s]
            if not id then return nil end
            local it = ITEMS[id]
            return { itemID = id, stackCount = it.stack or 1, quality = it.q,
                isBound = it.bind == 1, hasNoValue = it.sell == 0, hyperlink = link(id) }
        end,
        PickupContainerItem = function() return nil end,
    })
    override("C_Item.GetItemInfo", function(id)
        local it = ITEMS[id]
        if not it then return nil end
        return it.name, link(id), it.q, it.ilvl, 1, "x", "x", it.stack or 1, it.equip or "",
            "icon", it.sell, it.classID, it.sub, it.bind or 0
    end)
    override("C_Item.GetItemInfoInstant", function(id)
        local it = ITEMS[id]
        if not it then return nil end
        return id, "x", "x", it.equip or "", "icon", it.classID, it.sub
    end)
end

--- The price source. Pass 1 = absent; pass 2 = a fresh Auctionator scan that
--- prices both sellable items (installing the table IS what a scan does).
local function installPrices()
    override("Auctionator", InstallAuctionator({ prices = {
        [tostring(CLOTH)] = UNIT_CLOTH, [tostring(VEST)] = UNIT_VEST,
    } }))
end

local function buildWorld()
    installBags()
    override("Auctionator", nil)                 -- no fallback source either
    override("GetTime", function() return NOW end)
    override("time", function() return NOW end)
    override("InCombatLockdown", function() return false end)
    override("GetCurrentKeyBoardFocus", function() return nil end)
    override("IsShiftKeyDown", function() return false end)
    override("print", function(...)
        local parts = {}
        for i = 1, select("#", ...) do parts[#parts + 1] = tostring((select(i, ...))) end
        chat[#chat + 1] = table.concat(parts, " ")
    end)
    override("UnitName", function() return ME, nil end)
    -- ROGUE: plate is not wearable, so the vest is "not an upgrade" -> mail.
    override("UnitClass", function() return "Rogue", "ROGUE" end)
    override("UnitFactionGroup", function() return "Alliance", "Alliance" end)
    override("GetZoneText", function() return "Ironforge" end)
    override("GetRealmName", function() return "Forever-Test" end)
    override("C_GameRules", { GetCurrentGameModeRecordID = function() return 1 end })
    override("C_Timer", { After = function(delay, fn) if fn then fn() end end })
    override("GetInventorySlotInfo", function(name) return 5, name end)
    override("GetInventoryItemLink", function() return nil end)
end

-- --------------------------------------------------------------- instrument
local created
local function instrument()
    created = {}
    local base = _G.CreateFrame
    override("CreateFrame", function(kind, name, parent, template)
        local w = base(kind, name, parent, template)
        created[#created + 1] = w
        local ct = w.CreateTexture
        local cfs = w.CreateFontString
        w.CreateFontString = function(self, ...)
            local fs = cfs(self, ...)
            fs.SetTextColor = function(s, r, g, b, a) rawset(s, "__tc", { r, g, b, a }) end
            return fs
        end
        w.CreateTexture = function(self, ...)
            local t = ct(self, ...)
            t.SetVertexColor = function(s, r, g, b, a) rawset(s, "__vc", { r, g, b, a }) end
            return t
        end
        w.SetAlpha = function(s, a) rawset(s, "__alpha", a) end
        return w
    end)
end

local function kids(w) return rawget(w, "__children") or {} end
local function text(fs) return fs and fs:GetText() or nil end

--- Shown rows inside the scroll content (draw order).
local function shownRows()
    local list = {}
    for _, k in ipairs(kids(_G.FacteurScrollContent)) do
        if rawget(k, "__shown") and rawget(k, "__entry") ~= nil then list[#list + 1] = k end
    end
    return list
end
local function rowFor(name)
    for _, r in ipairs(shownRows()) do
        if has(text(r.label), name) then return r end
    end
end
local function chipOf(row) return row and text(row.chip and row.chip.label) end
local function reasonOf(row) return row and text(row.reason) end

--- The real REFRESH button: the footer's ghost whose label says REFRESH.
local function refreshButton()
    for _, w in ipairs(created or {}) do
        if w.label and has(text(w.label), "REFRESH") then return w end
    end
end

--- The window, built and shown over pass-1's world. Toggle -> OnShow -> the
--- automatic pass (which must stay quiet).
local function openWindow(files)
    reset()
    chat = {}
    buildWorld()
    local ns = loadFresh(files)
    ns.Alts:Set("bank", BANK)
    instrument()
    ns.Main:Toggle()
    OpenEverySection(ns)        -- QM-088: the window opens folded except LOOK
    return ns
end

local function said(needle)
    local n = 0
    for _, line in ipairs(chat) do
        if has(line, needle) then n = n + 1 end
    end
    return n
end

local function repliesFor(rows, id)
    local list = {}
    for _, r in ipairs(rows or {}) do
        if type(r.entry) == "table" and r.entry.itemID == id then list[#list + 1] = r end
    end
    return list
end

-- ---------------------------------------------------------------------- RUN
local function run(files)

-- ====================================================================== 1
-- THE JUDGE IS FRESH. No window: Judge:Verdicts twice, the world moved in
-- between. This is hypothesis 1 (a memoised input) answered directly: the
-- verdict follows the price source, the reason changes, the untouched row
-- does not move.
do
    reset()
    chat = {}
    buildWorld()
    local ns = loadFresh(files)
    ns.Alts:Set("bank", BANK)

    local first = ns.Judge:Verdicts()
    local c1 = repliesFor(first, CLOTH)[1] or {}
    local v1 = repliesFor(first, VEST)[1] or {}
    local t1 = repliesFor(first, TRINKET)[1] or {}
    -- QM-079: an unpriced REAGENT is no longer parked in Look -- the player's
    -- rule is "always send regents to the AH", so pass 1 is already an AH row
    -- whose reason says it has no price yet. The point of the block survives:
    -- pass 2 must replace that sentence with the real number.
    check("[1] pass 1: unpriced Silk Cloth is AH with the no-price line, never a fake route",
        c1.verdict == "auction" and has(c1.reason, "reagent -> AH (Auctionator not loaded)"),
        tostring(c1.verdict) .. "/" .. tostring(c1.reason))
    check("[1] pass 1: an unpriced plate the rogue cannot wear is mail -> bank alt",
        v1.verdict == "mail" and v1.to == BANK, tostring(v1.verdict) .. "/" .. tostring(v1.to))
    -- QM-102: TRINKET answers bindType 1, so the row's word is the client's own
    -- BoP -- the same word the hovered item's tooltip carries.
    check("[1] pass 1: the bound trinket is keep/BoP (bindType 1)",
        t1.verdict == "keep" and t1.reason == "BoP", tostring(t1.verdict) .. "/" .. tostring(t1.reason))

    installPrices()                                  -- the price source fills in
    local second = ns.Judge:Verdicts()
    local c2 = repliesFor(second, CLOTH)[1] or {}
    local v2 = repliesFor(second, VEST)[1] or {}
    local t2 = repliesFor(second, TRINKET)[1] or {}
    check("[1] pass 2: the priced Silk Cloth is auction",
        c2.verdict == "auction", tostring(c2.verdict) .. "/" .. tostring(c2.reason))
    check("[1] pass 2: its reason carries the new number, not pass 1's prose",
        has(c2.reason, "AH 3g 80s") and not has(c2.reason, "No AH price yet"),
        tostring(c2.reason))
    check("[1] pass 2: the priced plate flips mail -> auction (to the bank alt)",
        v2.verdict == "auction" and v2.to == BANK,
        tostring(v2.verdict) .. "/" .. tostring(v2.to) .. "/" .. tostring(v2.reason))
    check("[1] pass 2: the trinket whose world did not move is untouched",
        t2.verdict == t1.verdict and t2.reason == t1.reason,
        tostring(t2.verdict) .. "/" .. tostring(t2.reason))
end

-- ====================================================================== 2
-- THE BUTTON. World pass 1, window open, then the price source fills in and
-- the player clicks REFRESH. The CHIP and the REASON on the pooled row must
-- both change, and one line must say what moved.
do
    local ns = openWindow(files)
    check("[2] opening the window drew the unpriced row as AH",
        chipOf(rowFor("Silk Cloth")) ~= nil
        and has(chipOf(rowFor("Silk Cloth")), ns.Main.VerdictTag("auction")),
        tostring(chipOf(rowFor("Silk Cloth"))))
    -- The reason column is 36 characters wide (Main's Truncate), so the UI check
    -- pins the part the player actually sees; block [1] pins the whole sentence
    -- on the row data.
    check("[2] ...with the reagent no-price reason",
        has(reasonOf(rowFor("Silk Cloth")), "reagent -> AH (Auctionator not"),
        tostring(reasonOf(rowFor("Silk Cloth"))))
    check("[2] ...and the plate as MAIL",
        has(chipOf(rowFor("Heavy Plate Vest")), ns.Main.VerdictTag("mail")),
        tostring(chipOf(rowFor("Heavy Plate Vest"))))
    check("[2] the automatic pass on open printed no refresh line",
        said("refresh:") == 0, table.concat(chat, " | "))

    installPrices()
    chat = {}
    local btn = refreshButton()
    check("[2] the footer has a REFRESH button to click", btn ~= nil)
    if btn then btn.__scripts.OnClick(btn) end

    check("[2] after the click the chip is AH", 
        has(chipOf(rowFor("Silk Cloth")), ns.Main.VerdictTag("auction")),
        tostring(chipOf(rowFor("Silk Cloth"))))
    check("[2] ...and the reason names the new price",
        has(reasonOf(rowFor("Silk Cloth")), "AH 3g 80s"),
        tostring(reasonOf(rowFor("Silk Cloth"))))
    check("[2] the pooled plate row's chip changed too",
        has(chipOf(rowFor("Heavy Plate Vest")), ns.Main.VerdictTag("auction")),
        tostring(chipOf(rowFor("Heavy Plate Vest"))))
    check("[2] the untouched trinket row still reads keep",
        has(chipOf(rowFor("Battered Trinket")), ns.Main.VerdictTag("keep")),
        tostring(chipOf(rowFor("Battered Trinket"))))
    check("[2] the manual pass printed one line: rows=3 changed=2",
        said("refresh: rows=3 changed=2") == 1, table.concat(chat, " | "))
    check("[2] ...and it says the paint moved with the data (repainted=2)",
        said("changed=2 repainted=2") == 1, table.concat(chat, " | "))
    check("[2] the click printed exactly one refresh line",
        said("refresh:") == 1, table.concat(chat, " | "))

    -- =================================================================== 3
    -- An unchanged world: changed=0 is CORRECT, and it must not print a hint.
    chat = {}
    local btn2 = refreshButton()
    if btn2 then btn2.__scripts.OnClick(btn2) end
    check("[3] a second click on an unchanged world says changed=0",
        said("refresh: rows=3 changed=0") == 1, table.concat(chat, " | "))
    check("[3] ...and prints no repainted hint (nothing moved)",
        said("repainted=") == 0, table.concat(chat, " | "))
    check("[3] ...and the row still reads AH",
        has(chipOf(rowFor("Silk Cloth")), ns.Main.VerdictTag("auction")),
        tostring(chipOf(rowFor("Silk Cloth"))))
end

-- ====================================================================== 4
-- /fac rescan: same function, same line, same paint. The slash path must not
-- disagree with the button.
do
    local ns = openWindow(files)
    installPrices()
    chat = {}
    _G.SlashCmdList.FACTEUR("rescan")
    check("[4] /fac rescan repaints the row's chip",
        has(chipOf(rowFor("Silk Cloth")), ns.Main.VerdictTag("auction")),
        tostring(chipOf(rowFor("Silk Cloth"))))
    check("[4] /fac rescan prints the same refresh line as the button",
        said("refresh: rows=3 changed=2 repainted=2") == 1, table.concat(chat, " | "))
    check("[4] /fac rescan keeps its own historic line",
        said("rescanned: 3 stack(s)") == 1, table.concat(chat, " | "))
end

-- ====================================================================== 5
-- The automatic path: silent, but not lazy. Close/reopen with the new world
-- in place -> the paint follows, and no refresh line is printed.
do
    local ns = openWindow(files)
    installPrices()
    chat = {}
    ns.Main:Toggle()          -- hide
    ns.Main:Toggle()          -- show -> OnShow -> automatic Refresh()
    OpenEverySection(ns)      -- QM-088: a fresh open is folded except LOOK
    check("[5] the automatic pass repainted the chip",
        has(chipOf(rowFor("Silk Cloth")), ns.Main.VerdictTag("auction")),
        tostring(chipOf(rowFor("Silk Cloth"))))
    check("[5] ...and stayed silent (no refresh line)",
        said("refresh:") == 0, table.concat(chat, " | "))
end

    print(("\n%d passed, %d failure(s)"):format(passes, failures))
    if failures > 0 then error("refresh suite failures: " .. failures) end
end

_G.RUN = run
