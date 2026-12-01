-- qm017.lua -- QM-017 evidence: the fold caret is Hairline's open chevron, the
-- list is spaced (row gaps, header gap, section gap), and stacks of ONE item are
-- grouped into ONE row with their total. Run AFTER harness.lua (it uses that
-- strict widget/API stub); it replaces RUN, so it runs on its own:
--
--   node run.js <addonDir> harness.lua qm017.lua
--
-- The heart of the card: 4 stacks of the same item, split across 2 bags, are
-- ONE row reading "x24 / 24 total in 4 stacks", while Judge still emits 4 rows
-- (display-only aggregation) and the coin still counts every stack.

unpack = unpack or table.unpack

local out = print           -- harness.lua's print; scenarios capture _G.print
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

-- Cloth: 6 per stack; ore: 1 per stack; a rag at the vendor.
local ITEMS = {
    [2589] = { name = "Linen Cloth", classID = 7, sub = 5, ilvl = 1, q = 1, sell = 1, stack = 6 },
    [2770] = { name = "Copper Ore", classID = 7, sub = 7, ilvl = 1, q = 1, sell = 1 },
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
    -- QM-016's fixture rules: a warrior with empty slots and no quest hiding.
    override("UnitClass", function() return "Warrior", "WARRIOR" end)
    override("GetInventorySlotInfo", function(name) return 5, name end)
    override("GetInventoryItemLink", function() return nil end)
end

local function installPrices()
    override("CraftersJournalDB", { track = { ["gm14-Alliance"] = {
        v = 3, time = 1795821523, packed = ";2589:5:250000:?=1;" } } })
end

-- 4 Linen stacks (6 each) in bag 0 and bag 1, plus one Copper Ore.
local SPLIT = { [0] = { 2589, 2589 }, [1] = { 2589, 2589, 2770 } }

-- --------------------------------------------------------------- instrument
-- The stub records nothing about colour, size, anchors or rotation: wrap
-- CreateFrame AFTER the addon loads (ux1's template) so only the window's own
-- widgets are wrapped, and rawset what the suite reads back.
local function instrument()
    local base = _G.CreateFrame
    override("CreateFrame", function(kind, name, parent, template)
        local w = base(kind, name, parent, template)
        local ct = w.CreateTexture
        w.CreateTexture = function(self, ...)
            local t = ct(self, ...)
            t.SetVertexColor = function(s, r, g, b, a) rawset(s, "__vc", { r, g, b, a }) end
            t.SetSize = function(s, ww, hh) rawset(s, "__size", { ww, hh }) end
            t.SetPoint = function(s, ...)
                local pts = rawget(s, "__pts") or {}
                pts[#pts + 1] = { ... }
                rawset(s, "__pts", pts)
            end
            t.ClearAllPoints = function(s) rawset(s, "__pts", {}) end
            return t
        end
        w.SetAlpha = function(s, a) rawset(s, "__alpha", a) end
        w.SetSize = function(s, ww, hh) rawset(s, "__size", { ww, hh }) end
        w.SetHeight = function(s, hh) rawset(s, "__h", hh) end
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
local function yOf(w)
    local pts = rawget(w, "__pts")
    local p = pts and pts[#pts]
    return p and -(p[5] or 0) or nil
end
local function shown(pred)
    local list = {}
    for _, k in ipairs(kids(_G.FacteurScrollContent)) do
        if rawget(k, "__shown") and pred(k) then list[#list + 1] = k end
    end
    table.sort(list, function(a, b) return (yOf(a) or 0) < (yOf(b) or 0) end)
    return list
end
local function shownRows() return shown(function(k) return rawget(k, "__entry") ~= nil end) end
local function shownHeaders() return shown(function(k) return rawget(k, "__key") ~= nil end) end
local function rowFor(name)
    for _, r in ipairs(shownRows()) do
        if has(text(r.label), name) then return r end
    end
end
local function headerFor(key)
    for _, h in ipairs(shownHeaders()) do
        if rawget(h, "__key") == key then return h end
    end
end
local function sectionKeys(ns)
    local info = ns.Main.LayoutInfo()
    local parts = {}
    for _, s in ipairs(info and info.sections or {}) do
        parts[#parts + 1] = s.key .. "=" .. s.count .. (s.collapsed and "(folded)" or "")
    end
    return table.concat(parts, " ")
end

local function openWindow(files, contents, roles, withPrices)
    reset()
    installBags(contents)
    if withPrices then installPrices() end
    local ns = loadFresh(files)
    for key, toon in pairs(roles or {}) do ns.Alts:Set(key, toon) end
    -- QM-023: a material has no automatic profession route any more, so a
    -- non-priced world keeps its two MAIL rows as PLAYER classifications (the
    -- window must still draw a mail group). A priced world is left alone: there
    -- the linen is sold, which is exactly what block [2] measures.
    if not withPrices then
        ns.Judge:SetOverride(2589, "mail", "Coppergate")   -- Linen Cloth
        ns.Judge:SetOverride(2770, "mail", "Coppergate")   -- Copper Ore
    end
    instrument()
    ns.Main:Toggle()
    OpenEverySection(ns)        -- QM-088: the window opens folded except LOOK
    return ns
end

-- ---------------------------------------------------------------------- RUN
local function run(files)
    local ROLES = { bank = "Coppergate" }

    -- ============================================== 1 one row per item, per bag
    do
        local ns = openWindow(files, SPLIT, ROLES, false)
        local info = ns.Main.LayoutInfo()
        check("[1] the window builds over two bags", _G.FacteurFrame ~= nil)
        local judgeRows = (ns.Judge.last and ns.Judge.last.rows) or {}
        check("[1] Judge still emits one row per stack (5 stacks, display only)",
            #judgeRows == 5, #judgeRows)
        check("[1] 5 stacks over 2 items draw 2 rows", #shownRows() == 2, #shownRows())
        check("[1] the section counts rows drawn, not stacks",
            sectionKeys(ns) == "mail:Coppergate=2", sectionKeys(ns))

        local linen = rowFor("Linen Cloth")
        check("[1] the 4 Linen stacks across 2 bags are one row", linen ~= nil)
        check("[1] ...showing the summed stack total after the name",
            linen and has(text(linen.label), "Linen Cloth |cffa2a5a9x24|r"), linen and text(linen.label))
        check("[1] ...with the subtext '24 total in 4 stacks'",
            linen and has(text(linen.hint), "24 total in 4 stacks"), linen and text(linen.hint))
        check("[1] ...and one icon, once, not one per stack",
            linen and rawget(linen.icon, "__size")[1] == 16, linen and tostring(rawget(linen.icon, "__size")))
        check("[1] the item's own chip still reads its verdict",
            linen and has(text(linen.chip.label), "MAIL"), linen and text(linen.chip.label))
        check("[1] the grouped row keeps the first stack's entry for the tooltip/click",
            linen and rawget(linen, "__itemID") == 2589, linen and tostring(rawget(linen, "__itemID")))

        local ore = rowFor("Copper Ore")
        check("[1] a different item in another bag keeps its own row",
            ore ~= nil and has(text(ore.label), "Copper Ore") and not has(text(ore.label), "x"))
        check("[1] ...and no stack subtext", ore and (rawget(ore.hint, "__shown") ~= true or text(ore.hint) == ""))

        -- The window's summary counts drawn rows too, so the badge, the header
        -- and the summary can never disagree.
        check("[1] the summary reads 2 rows", has(info.summary, "2 items"), info.summary)
        check("[1] ...and its mail count is rows, not stacks",
            has(info.summary, "mail 2 (Coppergate 2)"), info.summary)

        -- Selection and ApplyVerdict stay per itemID: one group, one override.
        local calls = 0
        local real = ns.Judge.SetOverride
        ns.Judge.SetOverride = function(self, id, verdict, to)
            calls = calls + 1
            return real(self, id, verdict, to)
        end
        local kept = 0
        for _, r in ipairs(judgeRows) do
            if type(r) == "table" and type(r.entry) == "table" and r.entry.itemID == 2589 then kept = kept + 1 end
        end
        check("[1] all 4 stacks are one itemID", kept == 4, kept)
        if linen and linen.chip then linen.chip.__scripts.OnClick(linen.chip, "LeftButton") end
        check("[1] one chip click overrides the item once, not once per stack",
            calls == 1 and ns.db.overrides[2589] ~= nil, calls)
    end

    -- ================================================= 2 the coin, per stack
    do
        -- Priced Linen: 4 stacks of 6 at 5g each, and the net-of-cut total must
        -- still count 24 items. 24 x 50000 x 0.95 = 114g.
        local ns = openWindow(files, SPLIT, ROLES, true)
        local info = ns.Main.LayoutInfo()
        local linen = rowFor("Linen Cloth")
        check("[2] the priced group shows its summed count", linen and has(text(linen.label), "x24"),
            linen and text(linen.label))
        check("[2] the AH pile's coin counts every stack, not the one row",
            has(info.summary, "~114g 0s"), info.summary)
    end

    -- ============================================ 3 the caret (Hairline form)
    do
        local ns = openWindow(files, SPLIT, ROLES, false)
        local h = headerFor("mail:Coppergate")
        local c = h and h.caret
        check("[3] the header draws the caret (not a text glyph)",
            c ~= nil and type(c) == "table" and c.arms ~= nil, type(c))
        check("[3] ...two hairline arms, both turned 45 degrees",
            c and #c.arms == 2
            and math.abs(math.abs(c.arms[1].__rot) - math.pi / 4) < 0.01
            and math.abs(math.abs(c.arms[2].__rot) - math.pi / 4) < 0.01,
            c and tostring(c.arms[1].__rot) .. "/" .. tostring(c.arms[2].__rot))
        check("[3] ...one hairline thick", c and rawget(c.arms[1], "__size")[2] == 1,
            c and tostring(rawget(c.arms[1], "__size")[2]))
        -- QM-030: two hairlines are the WHOLE glyph -- the turned square that
        -- used to sit in the apex read as a third mark and is gone.
        check("[3] ...and nothing else at the tip (QM-030: no dart)", c and c.dart == nil,
            c and tostring(c.dart))
        -- Octant colours come from the skin tokens, not a new palette.
        local dim = ns.Skin and ns.Skin.T and ns.Skin.T.textDim
        check("[3] ...in the skin's dim text token",
            c and dim and math.abs(c.arms[1].__vc[1] - dim[1]) < 0.01
            and math.abs(c.arms[1].__vc[2] - dim[2]) < 0.01,
            c and tostring(c.arms[1].__vc and c.arms[1].__vc[1]))

        local function pos(t) local p = rawget(t, "__pts") or {} p = p[#p] return p and p[4], p and p[5] end
        local ox, oy = pos(c.arms[1])
        check("[3] open: the apex points down (arm centres level, above the apex)",
            ox and oy and math.abs(oy + 0.13) < 0.1 and ox > 18, tostring(ox) .. "/" .. tostring(oy))
        h.__scripts.OnClick(h)
        local fx, fy = pos(c.arms[1])
        check("[3] folded: the glyph turns 90 degrees (apex right, arms stacked)",
            c.open == false and fx and fy and math.abs(fx - 16.13) < 0.1 and math.abs(fy + 2.47) < 0.1,
            tostring(fx) .. "/" .. tostring(fy))
        h.__scripts.OnClick(h)
        local bx, by = pos(c.arms[1])
        check("[3] unfolding turns it back", c.open == true and math.abs(bx - ox) < 0.01 and math.abs(by - oy) < 0.01,
            tostring(bx) .. "/" .. tostring(by))
    end

    -- ========================================================== 4 the margins
    do
        -- Two sections (mail + vendor), so the 8px section gap is exercised too.
        local ns = openWindow(files, { [0] = { 2589, 2589, 2770 }, [1] = { 2589, 2589, 7001 } }, ROLES, false)
        local info = ns.Main.LayoutInfo()
        local ordered = {}
        for _, k in ipairs(kids(_G.FacteurScrollContent)) do
            if rawget(k, "__shown") and (rawget(k, "__entry") or rawget(k, "__key")) then ordered[#ordered + 1] = k end
        end
        table.sort(ordered, function(a, b) return yOf(a) < yOf(b) end)
        local expected, ey = {}, 0
        for n, s in ipairs(info.sections) do
            if n > 1 then ey = ey + 8 end
            expected[#expected + 1] = ey
            ey = ey + 28
            if not s.collapsed then
                ey = ey + 4
                for _ = 1, s.count do
                    expected[#expected + 1] = ey
                    ey = ey + 32
                end
                ey = ey - 2
            end
        end
        local actual = {}
        for _, k in ipairs(ordered) do actual[#actual + 1] = yOf(k) end
        local same = #actual == #expected and #expected > 0
        if same then
            for i = 1, #expected do
                if actual[i] ~= expected[i] then same = false end
            end
        end
        check("[4] 28px headers, a 4px gap under the rule, 30px rows 2px apart",
            same, table.concat(actual, ","))
        check("[4] the content is as tall as the last line + 4px",
            (rawget(_G.FacteurScrollContent, "__h") or 0) == math.max(ey + 4, 100),
            tostring(rawget(_G.FacteurScrollContent, "__h")) .. " vs " .. tostring(ey + 4))
        check("[4] the scroll starts below the tab bar, the filter row and room (LIST_TOP = 38+tab bar+26+32+4)",
            (function()
                local p = rawget(_G.FacteurScrollFrame, "__pts") or {}
                p = p[1]
                -- QM-032: re-pinned from -100; the tab bar (ns.Tabs.H, read live) now
                -- sits between the title band and the summary line
                return p and p[1] == "TOPLEFT" and p[5] == -(100 + ns.Tabs.H)
            end)(), tostring((rawget(_G.FacteurScrollFrame, "__pts") or {})[1] and (rawget(_G.FacteurScrollFrame, "__pts") or {})[1][5]))
    end

    -- ==================================== 5 grouping never changes a verdict
    do
        local ns = openWindow(files, SPLIT, ROLES, false)
        local judgeRows = (ns.Judge.last and ns.Judge.last.rows) or {}
        local perStack = {}
        for _, r in ipairs(judgeRows) do
            local e = type(r) == "table" and r.entry or nil
            if type(e) == "table" then
                perStack[e.itemID] = (perStack[e.itemID] or 0) + tonumber(e.count or 1)
            end
        end
        check("[5] the judge's own rows still carry every stack (24 Linen total)",
            perStack[2589] == 24, tostring(perStack[2589]))
        -- Muting the section keeps the group a group, dimmed and still listed.
        ns.Main.filterChips.mail.__scripts.OnClick(ns.Main.filterChips.mail, "LeftButton")
        check("[5] a muted section still shows the one grouped row",
            sectionKeys(ns) == "muted=2" and #shownRows() == 2, sectionKeys(ns) .. " / " .. #shownRows())
        local linen = rowFor("Linen Cloth")
        check("[5] ...dimmed, with its subtext", linen and rawget(linen, "__alpha") and rawget(linen, "__alpha") < 0.6
            and has(text(linen.hint), "24 total in 4 stacks"), linen and tostring(rawget(linen, "__alpha")))
    end

    -- ================================================ 6 single stacks unchanged
    do
        local ns = openWindow(files, { [0] = { 2770, 7001 } }, ROLES, false)
        check("[6] two different single items draw two rows", #shownRows() == 2, #shownRows())
        local ore = rowFor("Copper Ore")
        check("[6] a one-stack item has no xN and no subtext",
            ore and not has(text(ore.label), " x")
            and (rawget(ore.hint, "__shown") ~= true or text(ore.hint) == ""),
            ore and text(ore.label))
        check("[6] the summary counts them as before", has(ns.Main.LayoutInfo().summary, "2 items"))
    end

    out(("\n%d passed, %d failure(s)"):format(passes, failures))
    if failures > 0 then error("qm017 failures: " .. failures) end
end

_G.RUN = run
