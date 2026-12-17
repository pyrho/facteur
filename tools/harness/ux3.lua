-- ux3.lua -- QM-013 evidence: the visual layer (UI/Skin.lua) on the /fac and
-- /gold windows, run AFTER harness.lua (which supplies the strict widget stub):
--
--   node run.js <addonDir> harness.lua ux3.lua
--
-- Display only. Every check reads what the window actually drew -- vertex
-- colours, alpha, height, text -- through instrumented widgets, and the last
-- block drives a real chip click to prove the skin never changed a verdict.
-- The tokens are Polestar Hairline's (UI/Skin.lua documents the source); the
-- numbers here are the ones the skin must wear, not the ones it happens to
-- compute.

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

local DOT = "\194\183"

-- ----------------------------------------------------------------- the world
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

local ITEMS = {
    [3322] = { name = "Soulbound Plate", classID = 4, sub = 4, ilvl = 40, q = 4, sell = 90, bind = 1,
        equip = "INVTYPE_CHEST" },
    [2318] = { name = "Light Leather", classID = 7, sub = 6, ilvl = 1, q = 1, sell = 2 },
    [2770] = { name = "Copper Ore", classID = 7, sub = 7, ilvl = 1, q = 1, sell = 1 },
    [2589] = { name = "Linen Cloth", classID = 7, sub = 5, ilvl = 1, q = 1, sell = 1, stack = 6 },
    [7001] = { name = "Tattered Rag", classID = 15, sub = 0, ilvl = 1, q = 0, sell = 40 },
}

local function installBags(contents)
    local function link(id)
        return ("|cff9d9d9d|Hitem:%d::::::::::|h[%s]|h|r"):format(id, ITEMS[id].name)
    end
    override("C_Container", {
        GetContainerNumSlots = function(bag) return #(contents[bag] or {}) end,
        GetContainerItemLink = function(bag, slot)
            local id = (contents[bag] or {})[slot]
            return id and link(id) or nil
        end,
        GetContainerItemInfo = function(bag, slot)
            local id = (contents[bag] or {})[slot]
            if not id then return nil end
            local it = ITEMS[id]
            return { itemID = id, stackCount = it.stack or 1, quality = it.q,
                isBound = it.bind == 1, hasNoValue = it.sell == 0,
                questID = (it.classID == 12) and 1 or nil }
        end,
        PickupContainerItem = function() return nil end,
        PickupInventoryItem = function() return nil end,
    })
    override("C_Item.GetItemInfo", function(id)
        local it = ITEMS[id]
        if not it then return nil end
        return it.name, link(id), it.q, it.ilvl, 1, "x", "x", it.stack or 1, it.equip or "",
            "icon", it.sell, it.classID, it.sub, it.bind or 0, 0, 0, false
    end)
    override("C_Item.GetItemInfoInstant", function(id)
        local it = ITEMS[id]
        if not it then return nil end
        return id, "x", "x", it.equip or "", "icon", it.classID, it.sub
    end)
    -- QM-016: a warrior with empty slots -- the fixture's bound plate is then a
    -- real upgrade, so the one keep row this suite pins still exists.
    override("UnitClass", function() return "Warrior", "WARRIOR" end)
    override("GetInventorySlotInfo", function(name) return 5, name end)
    override("GetInventoryItemLink", function() return nil end)
end

-- --------------------------------------------------------------- instrument
-- The stub keeps no colour, alpha, size or anchor: record what the window
-- draws on the widget itself (ux1's template, plus SetTextColor).
local function instrument()
    local base = _G.CreateFrame
    override("CreateFrame", function(kind, name, parent, template)
        local w = base(kind, name, parent, template)
        local ct = w.CreateTexture
        w.CreateTexture = function(self, ...)
            local t = ct(self, ...)
            t.SetVertexColor = function(s, r, g, b, a) rawset(s, "__vc", { r, g, b, a }) end
            t.SetSize = function(s, ww, hh) rawset(s, "__size", { ww, hh }) end
            t.SetHeight = function(s, hh) rawset(s, "__h", hh) end
            t.SetWidth = function(s, ww) rawset(s, "__w", ww) end
            return t
        end
        local cf = w.CreateFontString
        w.CreateFontString = function(self, ...)
            local f = cf(self, ...)
            f.SetTextColor = function(s, r, g, b) rawset(s, "__tc", { r, g, b }) end
            return f
        end
        w.SetAlpha = function(s, a) rawset(s, "__alpha", a) end
        w.GetAlpha = function(s) return rawget(s, "__alpha") or 1 end
        w.SetSize = function(s, ww, hh) rawset(s, "__size", { ww, hh }) end
        w.SetHeight = function(s, hh) rawset(s, "__h", hh) end
        w.SetTextColor = function(s, r, g, b) rawset(s, "__tc", { r, g, b }) end
        w.SetPoint = function(s, ...)
            local pts = rawget(s, "__pts") or {}
            pts[#pts + 1] = { ... }
            rawset(s, "__pts", pts)
        end
        w.ClearAllPoints = function(s) rawset(s, "__pts", {}) end
        return w
    end)
end

local function kids(w) return rawget(w, "__children") or {} end
local function text(fs) return fs and fs:GetText() or nil end

local function shownRows()
    local list = {}
    for _, k in ipairs(kids(_G.FacteurScrollContent)) do
        if rawget(k, "__shown") and rawget(k, "__entry") ~= nil then list[#list + 1] = k end
    end
    table.sort(list, function(a, b)
        local pa, pb = rawget(a, "__pts"), rawget(b, "__pts")
        return -(pa and pa[#pa][5] or 0) < -(pb and pb[#pb][5] or 0)
    end)
    return list
end

local function shownHeaders()
    local list = {}
    for _, k in ipairs(kids(_G.FacteurScrollContent)) do
        if rawget(k, "__shown") and rawget(k, "__key") ~= nil then list[#list + 1] = k end
    end
    return list
end

local function rowFor(name)
    for _, r in ipairs(shownRows()) do
        if has(text(r.label), name) then return r end
    end
end

--- Colour equality with a tolerance (the tokens are 8-bit hex).
local function same(a, b)
    if type(a) ~= "table" or type(b) ~= "table" then return false end
    for i = 1, 4 do
        if math.abs((a[i] or 0) - (b[i] or 0)) > 0.004 then return false end
    end
    return true
end

--- The first texture child of `w` drawn in colour `col`.
local function textureIn(w, col)
    for _, k in ipairs(kids(w)) do
        local vc = rawget(k, "__vc")
        if vc and same(vc, col) then return k end
    end
end

local function fontStrings(w)
    local list = {}
    for _, k in ipairs(kids(w)) do
        if rawget(k, "__kind") == "FontString" then list[#list + 1] = k end
    end
    return list
end

local function findText(w, needle)
    for _, fs in ipairs(fontStrings(w)) do
        if has(text(fs), needle) then return fs end
    end
end

local EIGHT = { [0] = { 3322, 2318, 2770, 2589, 2589, 7001 } }
local ROLES = { bank = "Coppergate" }

--- "keep=1 mail:Brigid=2 ..." from a LayoutInfo record (test detail only).
local function sectionsOf(info)
    local parts = {}
    for _, s in ipairs(info and info.sections or {}) do
        parts[#parts + 1] = s.key .. "=" .. s.count
    end
    return table.concat(parts, " ")
end

local function openWindow(files, contents, roles)
    reset()
    override("IsShiftKeyDown", function() return false end)
    installBags(contents)
    local ns = loadFresh(files)
    for key, toon in pairs(roles or {}) do ns.Alts:Set(key, toon) end
    instrument()
    ns.Main:Toggle()
    OpenEverySection(ns)        -- QM-088: the window opens folded except LOOK
    return ns
end

-- ---------------------------------------------------------------------- RUN
local function run(files)
    -- ============================================================ 1 the tokens
    local ns = openWindow(files, EIGHT, ROLES)
    local S = ns.Skin
    check("[1] UI/Skin.lua loads and hands out a token table", type(S) == "table" and type(S.T) == "table")
    local n = 0
    for _ in pairs(S and S.T or {}) do n = n + 1 end
    check("[1] the token set is complete (23 tokens: QM-035 adds textSection/borderControl/stripeOdd/stripeEven, drops stripe/accentRule; QM-037 adds onAccent)", n == 23 and S.tokenCount == n, n)
    -- QM-037: the ink that rides on the accent fill is DERIVED from the accent
    -- (0.086 x its channels = #04120e over the 0cd29d accent), so a pale accent
    -- can never get light-on-light text.
    check("[1] onAccent is near-black and derived from the accent (not a literal)",
        S.T.onAccent[1] < 0.12 and S.T.onAccent[2] < 0.12 and S.T.onAccent[3] < 0.12
        and S.T.onAccent[4] == 1
        and math.abs(S.T.onAccent[1] - S.T.accent[1] * 0.086) < 1e-6
        and math.abs(S.T.onAccent[2] - S.T.accent[2] * 0.086) < 1e-6
        and math.abs(S.T.onAccent[3] - S.T.accent[3] * 0.086) < 1e-6,
        table.concat({ S.T.onAccent[1], S.T.onAccent[2], S.T.onAccent[3], S.T.onAccent[4] }, ","))
    local valid = true
    for k, v in pairs(S.T or {}) do
        if type(v) ~= "table" or #v ~= 4 then valid = false end
        for i = 1, 4 do
            local c = v and tonumber(v[i])
            if not c or c < 0 or c > 1 then valid = false end
        end
        if type(k) ~= "string" then valid = false end
    end
    check("[1] every token is r,g,b,a in 0..1", valid)
    local T = S.T
    check("[1] the accent is the skin's blue (#58a6ff)", T.accent[3] > 0.95 and T.accent[1] < 0.4,
        table.concat({ T.accent[1], T.accent[2], T.accent[3] }, ","))
    -- QM-115 re-pin: the ground moved from the cold 0.055 to the warm
    -- 0.069/0.058/0.047 (v0.29.0's whole point), so the old <0.06 R/G ceiling
    -- measured the OLD palette, not "near-black". The INTENT is unchanged and
    -- still bites: a mid-grey ground (0.15) fails this, as the scratch proof on
    -- this card's gate recorded.
    check("[1] the ground is near-black glass, not mid grey",
        T.bg[1] < 0.10 and T.bg[2] < 0.10 and T.bg[3] < 0.10 and T.bg[4] > 0.85,
        table.concat({ T.bg[1], T.bg[2], T.bg[3], T.bg[4] }, ","))
    check("[1] the body text is white, dim/muted are white at >= 0.5 alpha (QM-035 ramp)",
        T.text[1] > 0.9 and T.text[4] > 0.99 and T.textDim[1] > 0.9 and T.textDim[4] >= 0.5 and T.textMuted[4] >= 0.5)
    check("[1] the outline is a hairline (alpha <= 0.25)", T.border[4] <= 0.25, T.border[4])
    check("[1] the row bands are a black overlay, 0.1 odd / 0.2 even (QM-035)",
        T.stripeOdd[1] == 0 and math.abs(T.stripeOdd[4] - 0.1) < 1e-6 and math.abs(T.stripeEven[4] - 0.2) < 1e-6,
        T.stripeOdd[4] .. "/" .. T.stripeEven[4])

    -- ========================================================= 2 the title band
    local win = _G.FacteurFrame
    local bar = win and win.__qmHeaderBar
    check("[2] the window carries a title band", bar ~= nil)
    check("[2] the band is the panel token", bar and same(rawget(bar, "__vc"), T.panel),
        bar and table.concat(rawget(bar, "__vc") or {}, ","))
    check("[2] the band is the 38px title strip, inset by a pixel",
        bar and rawget(bar, "__h") == 37, bar and rawget(bar, "__h"))
    check("[2] the band has a catch-light along its top edge", win and win.__qmHeaderCatch ~= nil)
    local rule = textureIn(win, T.divider)
    check("[2] a one-pixel hairline rule (not accent) closes the band", rule ~= nil and rawget(rule, "__h") == 1)

    -- ========================================================== 3 version chip
    local chip = win and win.__qmVersionChip
    check("[3] the title band carries a version chip", chip ~= nil)
    check("[3] the chip reads v plus the addon version", chip and text(chip.label) == "v" .. ns.version,
        chip and text(chip.label))
    check("[3] the chip never takes the click meant for a window drag",
        chip and rawget(chip.__scripts or {}, "OnClick") == nil)

    -- =============================================================== 4 striping
    local rows = shownRows()
    -- QM-017: 6 stacks, the two Linen ones are one grouped row.
    check("[4] five rows are drawn (six stacks, Linen grouped)", #rows == 5, #rows)
    local banded, plain, alternating = 0, 0, true
    for i, r in ipairs(rows) do
        local stripe = r.__qmStripe
        if not stripe then alternating = false break end
        local on = stripe:IsShown()
        if on then banded = banded + 1 else plain = plain + 1 end
        -- QM-035: every row carries a band now; only its strength alternates
        if not on then alternating = false end
        local want = (i % 2 == 0) and T.stripeEven or T.stripeOdd
        if not same(rawget(stripe, "__vc"), want) then alternating = false end
    end
    check("[4] every row has a band texture", alternating or banded + plain == #rows)
    check("[4] every row is banded, even rows at 0.2 and odd rows at 0.1", alternating, banded .. " banded / " .. plain .. " plain")
    check("[4] the second row wears the even stripe token",
        rows[2] and same(rawget(rows[2].__qmStripe, "__vc"), T.stripeEven),
        rows[2] and table.concat(rawget(rows[2].__qmStripe, "__vc") or {}, ","))

    -- ============================================================== 5 hover
    local hovered = 0
    for _, r in ipairs(rows) do
        if textureIn(r, T.hover) then hovered = hovered + 1 end
    end
    check("[5] every row has a hover wash at the hover token", hovered == #rows, hovered .. "/" .. #rows)

    -- ========================================================= 6 chip pressed
    local rag = rowFor("Tattered Rag")
    local press = rag and rag.chip.__qmPress
    check("[6] a clickable chip carries a pressed wash", press ~= nil and same(rawget(press, "__vc"), T.accentPress))
    check("[6] the pressed wash starts hidden", press and press:IsShown() == false)
    rag.chip.__scripts.OnMouseDown(rag.chip)
    check("[6] mouse-down shows it", press and press:IsShown() == true)
    rag.chip.__scripts.OnMouseUp(rag.chip)
    check("[6] mouse-up hides it again", press and press:IsShown() == false)
    check("[6] the verdict colour on the chip is untouched by the press",
        text(rag.chip.label) == "|cffa2a5a9VEND|r", text(rag.chip.label))

    -- ======================================================= 7 section headers
    local heads = shownHeaders()
    local h = heads[1]
    local info0 = ns.Main.LayoutInfo()
    check("[7] one header per section, as the list drew them",
        h ~= nil and #heads == #info0.sections, #heads .. "/" .. #info0.sections)
    check("[7] the header underline is a hairline, not accent (QM-035)", h and same(rawget(h.__qmRule, "__vc"), T.divider)
        and not same(rawget(h.__qmRule, "__vc"), T.accent))
    check("[7] the underline is one pixel tall", h and rawget(h.__qmRule, "__h") == 1)
    check("[7] the count sits on a pill", h and h.__qmBadge ~= nil and rawget(h.__qmBadge, "__h") == 14)
    check("[7] the header label and count are still the QM-008 ones",
        h and text(h.label) == "Stay" and text(h.count) == "(1)", h and (text(h.label) .. text(h.count)))

    -- ================================================== 8 the mute chip state
    local chips = ns.Main.filterChips
    -- QM-256: one chip per route -- the BANK chip covers mail and auction.
    local auction = chips and chips.mail
    check("[8] the filter chips exist", auction ~= nil)
    auction.__scripts.OnClick(auction, "LeftButton")
    local edges = auction.__qmActive
    local shownEdges = 0
    for _, e in ipairs(edges or {}) do if e:IsShown() then shownEdges = shownEdges + 1 end end
    check("[8] muting a chip draws the accent box round it", shownEdges == 4, shownEdges)
    check("[8] the muted chip keeps its verdict colour and dims as before",
        text(auction.label) == "|cffffd200BANK|r" and auction:GetAlpha() < 0.6,
        text(auction.label) .. " alpha " .. tostring(auction:GetAlpha()))
    auction.__scripts.OnClick(auction, "LeftButton")
    shownEdges = 0
    for _, e in ipairs(auction.__qmActive or {}) do if e:IsShown() then shownEdges = shownEdges + 1 end end
    check("[8] un-muting removes the box", shownEdges == 0, shownEdges)
    check("[8] the sections came back", #shownRows() == 5 and #shownHeaders() == #info0.sections,
        #shownRows() .. "/" .. #shownHeaders())

    -- ================================================ 9 the Syndicator hint
    -- QM-012's hint must stay readable in the new palette: a dim line under the
    -- item name, on the faint band, never dimmer than the mute wash.
    local judge = ns.Judge
    local realVerdicts = judge.Verdicts
    judge.Verdicts = function()
        return { { entry = { itemID = 2589, name = "Linen Cloth", count = 1, quality = 1, icon = "icon" },
            verdict = "mail", to = "Coppergate", reason = "Mail to Coppergate",
            stockHint = "Coppergate has 12 [already stocked]" } }
    end
    ns.Main.Refresh()
    local linen = rowFor("Linen Cloth")
    check("[9] the hint row draws", linen ~= nil and #shownRows() == 1)
    check("[9] the hint text is the destination line", linen and has(text(linen.hint), "[already stocked]"),
        linen and text(linen.hint))
    check("[9] the hint is shown", linen and linen.hint:IsShown() == true)
    local tc = linen and rawget(linen.hint, "__tc")
    check("[9] the hint keeps the dim text colour (>= 0.7 on every channel)",
        tc and tc[1] >= 0.7 and tc[2] >= 0.7 and tc[3] >= 0.7, tc and table.concat(tc, ","))
    check("[9] the hint sits on a translucent band, not a slab (alpha <= 0.25)",
        linen and linen.__qmStripe and rawget(linen.__qmStripe, "__vc")[4] <= 0.25)
    check("[9] the hint never changes the verdict chip", linen and text(linen.chip.label) == "|cffffd200BANK|r",
        linen and text(linen.chip.label))
    judge.Verdicts = realVerdicts
    ns.Main.Refresh()

    -- ============================================== 10 no EllesmereUI, still looks
    check("[10] the harness has no EllesmereUI at all", rawget(_G, "EllesmereUI") == nil)
    local okPaint = pcall(ns.Eui.PaintShell, win)
    check("[10] PaintShell is a no-op without EUI, not an error", okPaint == true)
    check("[10] the window still shows after the EUI call", win:IsShown() == true)
    check("[10] and the skin is still drawn on it",
        win.__qmHeaderBar ~= nil and same(rawget(win.__qmHeaderBar, "__vc"), T.panel))
    check("[10] no EllesmereUI magic happened under the hood",
        rawget(_G, "EllesmereUI") == nil)

    -- ============================================== 11 the gold column's rows
    -- QM-014 moved the old /gold window's ledger onto the settings page's Gold
    -- column; QM-038 moved that readout to the GOLD tab, so the column is the
    -- two keep rows and nothing else now. The banding rule itself is still
    -- pinned on the item list above; what this block pins is the absence of a
    -- ledger here, with the header and the boxes as the positive controls.
    ns.db.gold = { Nocturne = { copper = 50000 }, Coppergate = { copper = 1200 } }
    local openedGold = pcall(ns.Settings.Open, ns.Settings, "gold")
    local gw = _G.FacteurSettings
    check("[11] the gold page opens", openedGold and gw ~= nil and gw:IsShown() == true)
    local goldRows = {}
    for _, k in ipairs(kids(gw)) do
        if rawget(k, "__qmStripe") then goldRows[#goldRows + 1] = k end
    end
    check("[11] QM-038: the GOLD column draws no ledger row any more", #goldRows == 0, #goldRows)
    check("[11] QM-038: ...and names no purse and no total",
        findText(gw, "(you)") == nil and findText(gw, "total") == nil,
        tostring(findText(gw, "(you)") or "-") .. " / " .. tostring(findText(gw, "total") or "-"))
    check("[11] QM-038: ...positive control: the GOLD header is still drawn",
        findText(gw, "GOLD") ~= nil)
    check("[11] the keep boxes are still two edit boxes",
        _G.FacteurKeepGold ~= nil and _G.FacteurKeepToon ~= nil)
    gw:Hide()

    -- ============================================ 12 display-only (behaviour)
    -- The chip click path still runs: the skin added textures and scripts, no
    -- verdict logic. AH -> VEND on one stack, exactly as before QM-013.
    local before = ns.Main.LayoutInfo()
    local countBefore = before and before.rowsShown
    local stack = rowFor("Linen Cloth")
    check("[12] the list still holds every row", countBefore == 5, countBefore)
    stack.chip.__scripts.OnClick(stack.chip, "LeftButton")
    local info = ns.Main.LayoutInfo()
    local textiles = 0
    for _, s in ipairs(info.sections) do
        if s.verdict == "vendor" then textiles = s.count end
    end
    check("[12] a chip click still moves the item to the next verdict", textiles >= 1, sectionsOf(info))
    check("[12] the window is still the 620x560 it was", rawget(win, "__size")[1] == 620
        and rawget(win, "__size")[2] == 560)

    -- ================================================ 13 the settings chrome
    -- QM-014 moved /gold onto this page; QM-013 dresses the page like /fac so
    -- the two windows read as one addon. Display only: it still builds, still
    -- opens, still shows the same ledger and boxes.
    local sx = _G.FacteurSettings
    check("[13] the settings page is built", sx ~= nil)
    if sx then
        pcall(ns.Settings.Open, ns.Settings, "gold")   -- the player's own entry
        -- QM-032: the page is INSIDE the /fac window, so the band, the accent rule and
        -- the version chip are the window's own (one of each, not two). What the page
        -- carries itself is an opaque ground (it has to hide the list under it) and the
        -- footer band behind its button row.
        check("[13] the page carries an OPAQUE window-ground wash (alpha 1: the list must not show through)",
            textureIn(sx, { T.bg[1], T.bg[2], T.bg[3], 1 }) ~= nil)
        local mainWin = _G.FacteurFrame
        check("[13] the page draws no title band, accent rule or version chip of its own (QM-032: the window's are above it)",
            sx.__qmHeaderBar == nil and sx.__qmAccentRule == nil and sx.__qmVersionChip == nil
            and sx.__qmGround == nil)
        check("[13] ...positive control: the window still carries its title band, rule and version chip",
            mainWin.__qmHeaderBar ~= nil and mainWin.__qmVersionChip ~= nil
            and text(mainWin.__qmVersionChip.label) == "v" .. ns.version,
            mainWin.__qmVersionChip and text(mainWin.__qmVersionChip.label))
        local fb = sx.__qmFooterBar
        check("[13] the page carries a footer band",
            fb ~= nil and same(rawget(fb, "__vc"), T.footer))
        local who = findText(sx, "WHO IS WHO")
        check("[13] WHO IS WHO carries a hairline underline (QM-035: not accent)",
            who ~= nil and who.__qmUnderline ~= nil
                and same(rawget(who.__qmUnderline, "__vc"), T.divider),
            who and text(who))
        local gilt = findText(sx, "GOLD")
        check("[13] GOLD carries the accent underline",
            gilt ~= nil and gilt.__qmUnderline ~= nil)
        -- QM-031: the "profession routing is off" note and the six profession
        -- boxes are gone. QM-032: the page is 618x497, what is left of the 620x560
        -- window under the 38px band and the 24px tab bar (and inside its outline).
        check("[13] the page is 618x497 (Tabs.PAGE_W x PAGE_H) inside the window",
            rawget(sx, "__size")[1] == ns.Tabs.PAGE_W and rawget(sx, "__size")[2] == ns.Tabs.PAGE_H
            and ns.Tabs.PAGE_W == 618 and ns.Tabs.PAGE_H == 497
            and rawget(sx, "__parent") == mainWin,
            tostring(rawget(sx, "__size")[1]) .. "x" .. tostring(rawget(sx, "__size")[2]))
        local note = findText(sx, "Profession routing is off")
        check("[13] QM-031: the profession-routing note is gone", note == nil, note and text(note))
        -- Positive control: the who-is-who group did not vanish from the page.
        check("[13] ...positive control: the Bank alt box is still drawn",
            findText(sx, "Bank alt") ~= nil)
        check("[13] QM-031: no profession box is on the page",
            findText(sx, "Tailoring") == nil and findText(sx, "Enchanting") == nil
            and findText(sx, "Leatherworking") == nil and findText(sx, "Blacksmithing") == nil)

        -- The autocomplete list is part of the page's look: same black glass.
        pcall(ns.Settings.DebugOpen, ns.Settings, "bank")
        local panel = _G.FacteurAutoComplete
        check("[13] the autocomplete list wears the popup ground",
            panel ~= nil and panel.__qmPopup ~= nil
                and same(rawget(panel.__qmPopup, "__vc"), T.panel))
        if panel then panel:Hide() end
        sx:Hide()
    end

    out(("\n%d passed, %d failure(s)"):format(passes, failures))
    if failures > 0 then error("ux3 failures: " .. failures) end
end

_G.RUN = run
