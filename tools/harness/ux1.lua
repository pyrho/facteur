-- ux1.lua -- QM-008 evidence: the grouped list, verdict chips, summary bar,
-- filter row and empty states of UI/Main.lua. Run AFTER harness.lua (it uses
-- that strict widget/API stub); it replaces RUN, so it runs on its own:
--
--   node run.js <addonDir> harness.lua ux1.lua
--
-- Every scenario loads the addon files into a fresh namespace over a fake bag
-- world and puts the stub world back afterwards. CreateFrame is wrapped (after
-- the addon files load) so the suite can read what the stub does not record:
-- vertex colours, alpha, size, anchor points and who created what.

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
local DASH = "\226\128\148"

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

local function loadFresh(files)
    local ns = {}
    for _, f in ipairs(files) do
        local chunk, err = load(f.code, "@" .. f.name)
        if not chunk then error("SYNTAX " .. f.name .. ": " .. tostring(err)) end
        local ok, e = pcall(chunk, "Facteur", ns)
        if not ok then error("LOAD FAILED " .. f.name .. ": " .. tostring(e)) end
    end
    return ns
end

-- id -> item. `stack` is the bag stack size; `uncached` means GetItemInfo
-- answers nil (the client has not got the item yet) while the Instant call works.
local ITEMS = {
    -- QM-034: this fixture row used to be a quest item the "show quest items"
    -- switch revealed. Quest items are never drawn now, and these drawing tests
    -- need their keep row to keep every index, so it is a bound trinket that
    -- lands on the same keep / "Soulbound" row (the quest rule is pinned in
    -- qm016.lua). Sorts before "Soulbound Plate", like the old name did.
    [1234] = { name = "Battered Trinket", classID = 15, sub = 0, ilvl = 1, q = 1, sell = 4, bind = 1 },
    [3322] = { name = "Soulbound Plate", classID = 4, sub = 4, ilvl = 40, q = 4, sell = 90, bind = 1,
        equip = "INVTYPE_CHEST" },
    [2318] = { name = "Light Leather", classID = 7, sub = 6, ilvl = 1, q = 1, sell = 2 },
    [2770] = { name = "Copper Ore", classID = 7, sub = 7, ilvl = 1, q = 1, sell = 1 },
    [2771] = { name = "Tin Ore", classID = 7, sub = 7, ilvl = 1, q = 3, sell = 1 },
    [2589] = { name = "Linen Cloth", classID = 7, sub = 5, ilvl = 1, q = 1, sell = 1, stack = 6 },
    [7001] = { name = "Tattered Rag", classID = 15, sub = 0, ilvl = 1, q = 0, sell = 40 },
    [9999] = { name = "Mystery Thing", classID = 15, sub = 0, ilvl = 1, q = 1, sell = 0, uncached = true },
}

--- Put a bag world in place: contents = { [bag] = { itemID, ... } }. Returns a
--- table that counts every Judge read, so a test can prove typing in the filter
--- box rescans nothing.
local function installBags(contents)
    local reads = { info = 0 }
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
            reads.info = reads.info + 1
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
        if not it or it.uncached then return nil end
        return it.name, link(id), it.q, it.ilvl, 1, "x", "x", it.stack or 1, it.equip or "",
            "icon", it.sell, it.classID, it.sub, it.bind or 0, 0, 0, false
    end)
    override("C_Item.GetItemInfoInstant", function(id)
        local it = ITEMS[id]
        if not it then return nil end
        return id, "x", "x", it.equip or "", "icon", it.classID, it.sub
    end)
    -- QM-016: a warrior with empty slots, so the fixture's bound plate is a
    -- real upgrade and the keep section these layout tests pin still exists.
    override("UnitClass", function() return "Warrior", "WARRIOR" end)
    override("GetInventorySlotInfo", function(name) return 5, name end)
    override("GetInventoryItemLink", function() return nil end)
    return reads
end

local EIGHT = { [0] = { 1234, 3322, 2318, 2770, 2771, 2589, 2589, 7001 } }

--- Crafter's Journal scan: Linen Cloth at 5g each (see harness.lua).
local function installPrices()
    override("CraftersJournalDB", { track = { ["gm14-Alliance"] = {
        v = 3, time = 1795821523, packed = ";2589:5:250000:?=1;" } } })
end

-- --------------------------------------------------------------- instrument
-- What the stub widgets do not keep: colour, alpha, size, anchors, creators.
local created
local function instrument()
    created = {}
    local base = _G.CreateFrame
    override("CreateFrame", function(kind, name, parent, template)
        local w = base(kind, name, parent, template)
        created[#created + 1] = w
        local ct = w.CreateTexture
        local cfs = w.CreateFontString
        -- QM-037: a button's label is a FontString child, so the two things the
        -- footer pins (its ink and its anchors) have to be recorded on the
        -- string the button creates, not only on the button.
        w.CreateFontString = function(self, ...)
            local fs = cfs(self, ...)
            fs.SetTextColor = function(s, r, g, b, a) rawset(s, "__tc", { r, g, b, a }) end
            fs.SetPoint = function(s, ...)
                local pts = rawget(s, "__pts") or {}
                pts[#pts + 1] = { ... }
                rawset(s, "__pts", pts)
            end
            fs.ClearAllPoints = function(s) rawset(s, "__pts", {}) end
            return fs
        end
        w.CreateTexture = function(self, ...)
            local t = ct(self, ...)
            t.SetVertexColor = function(s, r, g, b, a) rawset(s, "__vc", { r, g, b, a }) end
            t.SetSize = function(s, ww, hh) rawset(s, "__size", { ww, hh }) end
            -- QM-017: the caret arms are placed by their centres and turned by
            -- SetRotation, so the suite has to see a texture's points too.
            t.SetPoint = function(s, ...)
                local pts = rawget(s, "__pts") or {}
                pts[#pts + 1] = { ... }
                rawset(s, "__pts", pts)
            end
            t.ClearAllPoints = function(s) rawset(s, "__pts", {}) end
            return t
        end
        w.SetAlpha = function(s, a) rawset(s, "__alpha", a) end
        w.GetAlpha = function(s) return rawget(s, "__alpha") or 1 end
        w.SetSize = function(s, ww, hh) rawset(s, "__size", { ww, hh }) end
        w.SetHeight = function(s, hh) rawset(s, "__h", hh) end
        -- QM-037: the CTA's ink and the ghost's text are pinned by colour, so a
        -- fontstring's SetTextColor is recorded the way a texture's vertex
        -- colour already was (euitheme.lua does the same).
        w.SetTextColor = function(s, r, g, b, a) rawset(s, "__tc", { r, g, b, a }) end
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

--- Shown rows / headers inside the scroll content, top to bottom.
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

--- "keep:2 mail:Brigid:2 ..." from what the window last drew.
local function sectionKeys(ns)
    local info = ns.Main.LayoutInfo()
    local parts = {}
    for _, s in ipairs(info and info.sections or {}) do
        parts[#parts + 1] = s.key .. "=" .. s.count .. (s.collapsed and "(folded)" or "")
    end
    return table.concat(parts, " ")
end

--- A window over `contents`, built and shown. roles: { key = toon }.
local shift = false          -- what IsShiftKeyDown() answers
local function openWindow(files, contents, roles, withPrices)
    reset()
    override("IsShiftKeyDown", function() return shift end)
    local reads = installBags(contents)
    if withPrices then installPrices() end
    local ns = loadFresh(files)
    for key, toon in pairs(roles or {}) do ns.Alts:Set(key, toon) end
    -- QM-034: quest items are never drawn (qm016.lua pins that rule), and this
    -- fixture's keep row is a bound trinket so every index below keeps its place.
    -- QM-023: a material has no automatic profession route any more (the player
    -- sells mats on the AH), so this drawing fixture keeps its three MAIL rows
    -- the way a player can produce one: an explicit classification. The window
    -- must draw mail sections whatever produced them (header, sort by count,
    -- chips, summary, mute) -- that is what these checks are about.
    ns.Judge:SetOverride(2318, "mail", "Zephyrine")   -- Light Leather
    ns.Judge:SetOverride(2770, "mail", "Brigid")      -- Copper Ore
    ns.Judge:SetOverride(2771, "mail", "Brigid")      -- Tin Ore
    instrument()
    ns.Main:Toggle()
    return ns, reads
end

local function clickChip(row, button)
    row.chip.__scripts.OnClick(row.chip, button or "LeftButton")
end

-- ---------------------------------------------------------------------- RUN
local function run(files)
    local chat
    local function capture()
        chat = {}
        override("print", function(...)
            local parts = {}
            for i = 1, select("#", ...) do parts[#parts + 1] = tostring((select(i, ...))) end
            chat[#chat + 1] = table.concat(parts, " ")
        end)
    end
    local function said(needle)
        local n = 0
        for _, line in ipairs(chat or {}) do
            if has(line, needle) then n = n + 1 end
        end
        return n
    end
    local ROLES = { bank = "Coppergate" }

    -- ============================================================= 1 grouping
    do
        local ns = openWindow(files, EIGHT, ROLES, true)
        local win = _G.FacteurFrame
        check("[1] Main builds and shows with 8 items over 4 verdicts", win ~= nil and win:IsShown() == true)
        local info = ns.Main.LayoutInfo()
        -- QM-017: rows are grouped by itemID per destination, so the two Linen
        -- stacks (auction) are ONE drawn row, and a section count is rows
        -- drawn, not bag stacks. The bag still holds 8 stacks.
        check("[1] sections in the required order, with the right counts",
            sectionKeys(ns) == "keep=2 mail:Brigid=2 mail:Zephyrine=1 auction=1 vendor=1",
            sectionKeys(ns))
        local labels = {}
        for _, h in ipairs(shownHeaders()) do labels[#labels + 1] = text(h.label) .. text(h.count) end
        check("[1] header rows read label + count, in that order",
            table.concat(labels, " | ") == "Keep(2) | Mail to Brigid(2) | Mail to Zephyrine(1) | Auction house(1) | Vendor(1)",
            table.concat(labels, " | "))
        check("[1] the mail sections are sorted by item count, biggest first",
            info.sections[2].to == "Brigid" and info.sections[3].to == "Zephyrine")
        check("[1] each header carries the verdict chip (TAG in COLOR)",
            has(text(headerFor("keep").chip.label), "|cff4dd44dKEEP|r")
            and has(text(headerFor("mail:Brigid").chip.label), "|cffffd200MAIL|r")
            and has(text(headerFor("auction").chip.label), "|cff6bd999AH|r")
            and has(text(headerFor("vendor").chip.label), "|cffa2a5a9VEND|r"))
        -- QM-030: the caret is exactly two hairlines -- the small turned square
        -- "dart" that used to sit in the apex is gone (it read as a third mark).
        local caret = headerFor("keep").caret
        check("[1] the header draws an open chevron caret (two turned arms, no third mark)",
            type(caret) == "table" and caret.open == true and #caret.arms == 2
            and caret.dart == nil
            and math.abs(math.abs(caret.arms[1].__rot) - math.pi / 4) < 0.01
            and math.abs(math.abs(caret.arms[2].__rot) - math.pi / 4) < 0.01,
            type(caret) == "table" and tostring(caret.open) or type(caret))
        check("[1] the grouped bag draws 7 rows (8 stacks, Linen is two)",
            #shownRows() == 7, #shownRows())

        local summaryFS
        for _, k in ipairs(kids(_G.FacteurFrame)) do
            if rawget(k, "__name") == "FacteurSummary" then summaryFS = k end
        end
        local summary = text(summaryFS)
        check("[1] the summary bar is a FontString on the window", summaryFS ~= nil)
        -- QM-017: the summary counts DRAWN rows too (7: 8 stacks, Linen pairs).
        -- QM-029 re-pin: the AH row is mailed to the bank alt (Coppergate) in
        -- this world, so it counts in "mail" (4 = 3 mail rows + the AH one) and
        -- the target list names the bank alt.
        check("[1] summary says 7 rows", has(summary, "7 items"), summary)
        check("[1] summary carries each verdict count",
            has(summary, "keep 2") and has(summary, "mail 4") and has(summary, "AH 1")
            and has(summary, "vendor 1") and has(summary, "look 0"), summary)
        check("[1] summary names each mail target with its count",
            has(summary, "(Brigid 2, Coppergate 1, Zephyrine 1)"), summary)
        check("[1] summary joins the parts with the middle dot",
            has(summary, "7 items " .. DOT .. " keep 2 " .. DOT .. " mail 4"), summary)
        -- The coin is summed over every BAG STACK, grouped or not: two Linen
        -- stacks of 6 at 5g net 28g 50s each, the rag 40c. Grouping must not
        -- lose the second stack's money.
        check("[1] a priced AH/vendor pile adds ~ the total", has(summary, DOT .. " ~57g 0s"), summary)
        check("[1] the layout record carries the same line", info.summary == summary)

        -- Every row is a pooled frame: same widget set after another refresh.
        local before = {}
        for _, r in ipairs(shownRows()) do before[r] = true end
        ns.Main.Refresh()
        local reused = true
        for _, r in ipairs(shownRows()) do if not before[r] then reused = false end end
        check("[1] rows are pooled: a refresh reuses the same frames", reused and #shownRows() == 7)

        -- QM-017: spaced, not packed. From each section's own record: 8px gap
        -- between sections, a 28px header, 4px under its rule, then 30px rows
        -- 2px apart (no trailing gap after the last row of a section).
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
        local tidy, at = #actual == #expected and #expected > 0, 0
        if tidy then
            for i = 1, #expected do
                if actual[i] ~= expected[i] then tidy = false end
            end
            at = ey
        end
        check("[1] headers (28px) and rows (30px + 2px gaps) stack with 8px between sections",
            tidy and #ordered == 12, #ordered .. " lines at " .. table.concat(actual, ","))
        check("[1] the scroll content is tall enough for every drawn line (" .. at .. "px)",
            (rawget(_G.FacteurScrollContent, "__h") or 0) >= at, tostring(rawget(_G.FacteurScrollContent, "__h")))
        check("[1] the scroll content is 592 wide (620 less the 28px gutter), as the scroll maths expects",
            rawget(_G.FacteurScrollContent, "__size")[1] == 592)

        -- Row anatomy.
        local rag = rowFor("Tattered Rag")
        check("[1] a row has an icon, a name, a reason and a 44x18 chip",
            rag and rag.icon and rag.label and rag.reason and rag.chip
            and rawget(rag.chip, "__size")[1] == 44 and rawget(rag.chip, "__size")[2] == 18)
        check("[1] the chip shows TAG[verdict] in COLOR[verdict]",
            rag and text(rag.chip.label) == "|cffa2a5a9VEND|r", rag and text(rag.chip.label))
        check("[1] the row icon is 16px", rag and rawget(rag.icon, "__size")[1] == 16)
        local rare, common = rowFor("Tin Ore"), rowFor("Light Leather")
        local vc = rare and rawget(rare.iconBorder, "__vc")
        check("[1] a rare item gets a rare-blue icon border (entry.quality, 3rd GetItemInfo return)",
            vc and math.abs(vc[3] - 0.867) < 0.01 and vc[1] == 0, vc and table.concat(vc, ","))
        local cvc = common and rawget(common.iconBorder, "__vc")
        check("[1] a common item keeps a dim hairline border", cvc and cvc[4] < 0.5,
            cvc and table.concat(cvc, ","))
        local stack = rowFor("Linen Cloth")
        -- QM-017: the two 6-stacks are one row showing the summed 12.
        check("[1] a grouped stack shows the summed xN after the name", stack and has(text(stack.label), "x12"),
            stack and text(stack.label))
        check("[1] ...and its subtext says how the total was built",
            stack and has(text(stack.hint), "12 total in 2 stacks"), stack and text(stack.hint))
        check("[1] a single item shows no xN", rag and not has(text(rag.label), " x"), rag and text(rag.label))
        check("[1] the reason column is filled", rag and has(text(rag.reason), "Vendor"), rag and text(rag.reason))

        -- Window frame facts.
        check("[1] the window is 620x560", rawget(win, "__size")[1] == 620 and rawget(win, "__size")[2] == 560,
            table.concat(rawget(win, "__size") or {}, "x"))
    end

    -- ============================================================== 2 folding
    do
        local ns = openWindow(files, EIGHT, ROLES, true)
        local before = #shownRows()
        -- QM-017: folding turns the chevron 90 degrees (open points down, folded
        -- points right). The two poses are the same bars with their centres
        -- moved round the apex, so the arms' anchors are what changes.
        local caret = headerFor("keep").caret
        local function armXY(c, i)
            local p = rawget(c.arms[i], "__pts") or {}
            p = p[#p]
            return p and p[4], p and p[5]   -- SetPoint(anchor, frame, anchor, x, y)
        end
        local openX, openY = armXY(caret, 1)
        check("[2] the open chevron's first arm sits right of and above the apex",
            openX and openY and openX > 18 and math.abs(openY + 0.13) < 0.1,
            tostring(openX) .. "/" .. tostring(openY))
        headerFor("keep").__scripts.OnClick(headerFor("keep"))
        check("[2] collapsing Keep drops exactly its rows", #shownRows() == before - 2, #shownRows())
        local foldX, foldY = armXY(caret, 1)
        check("[2] the header stays and its chevron turns to the folded pose",
            caret.open == false and math.abs(math.abs(caret.arms[1].__rot) - math.pi / 4) < 0.01,
            tostring(caret.open))
        check("[2] fold = open turned 90 degrees (the arm's centre moves round the apex)",
            foldX and foldY and math.abs(foldY + 2.47) < 0.1 and math.abs(foldX - 16.13) < 0.1
            and math.abs(openY + 0.13) < 0.1,
            tostring(foldX) .. "/" .. tostring(foldY) .. " was " .. tostring(openX) .. "/" .. tostring(openY))
        check("[2] the layout record marks it folded", has(sectionKeys(ns), "keep=2(folded)"), sectionKeys(ns))
        check("[2] the header count still reads (2) while folded", text(headerFor("keep").count) == "(2)")
        local ok, err = pcall(ns.Main.Refresh)
        check("[2] a full Refresh with a folded section does not error", ok, err)
        check("[2] the fold survives a Refresh", #shownRows() == before - 2 and has(sectionKeys(ns), "keep=2(folded)"))
        headerFor("mail:Brigid").__scripts.OnClick(headerFor("mail:Brigid"))
        check("[2] a second fold drops its own rows too", #shownRows() == before - 4, #shownRows())
        headerFor("keep").__scripts.OnClick(headerFor("keep"))
        headerFor("mail:Brigid").__scripts.OnClick(headerFor("mail:Brigid"))
        check("[2] unfolding both restores every row", #shownRows() == before, #shownRows())
        check("[2] fold state is not saved (session only)",
            ns.db.collapsed == nil and ns.db.folded == nil and ns.db.muted == nil and ns.db.filter == nil)
    end

    -- =============================================================== 3 chips
    do
        local ns = openWindow(files, EIGHT, ROLES, true)
        capture()
        local calls = {}
        local real = ns.Judge.SetOverride
        ns.Judge.SetOverride = function(self, id, verdict, to)
            calls[#calls + 1] = { id = id, verdict = verdict, to = to }
            return real(self, id, verdict, to)
        end

        -- Light Leather: mail (Zephyrine) -> AH -> VEND -> LOOK -> KEEP -> MAIL
        local leather = rowFor("Light Leather")
        check("[3] the leather starts under Mail to Zephyrine",
            leather and leather.__verdict == "mail" and leather.__to == "Zephyrine")
        clickChip(leather)
        check("[3] a left click calls Judge:SetOverride with the next verdict (AH)",
            #calls == 1 and calls[1].id == 2318 and calls[1].verdict == "auction" and calls[1].to == nil,
            #calls .. ":" .. tostring(calls[1] and calls[1].verdict))
        check("[3] the item moved to the AH section on that Refresh",
            has(sectionKeys(ns), "auction=2") and not has(sectionKeys(ns), "mail:Zephyrine"), sectionKeys(ns))
        check("[3] the chip now reads AH", has(text(rowFor("Light Leather").chip.label), "AH"))
        clickChip(rowFor("Light Leather"))
        clickChip(rowFor("Light Leather"))
        check("[3] two more clicks walk VEND then LOOK",
            calls[2].verdict == "vendor" and calls[3].verdict == "look", calls[2].verdict .. "," .. calls[3].verdict)
        check("[3] the Look section appears, last", has(sectionKeys(ns), "vendor=1 look=1"), sectionKeys(ns))
        clickChip(rowFor("Light Leather"))
        check("[3] LOOK wraps around to KEEP", calls[4].verdict == "keep")
        clickChip(rowFor("Light Leather"))
        check("[3] KEEP goes to MAIL with a target (the bank alt: no profession route)",
            calls[5].verdict == "mail" and calls[5].to == "Coppergate", tostring(calls[5].verdict) .. "/" .. tostring(calls[5].to))
        shift = true
        clickChip(rowFor("Light Leather"))
        shift = false
        check("[3] shift-click goes backwards (MAIL -> KEEP)", calls[6].verdict == "keep", calls[6].verdict)
        shift = true
        clickChip(rowFor("Light Leather"))
        shift = false
        check("[3] shift-click again goes KEEP -> LOOK", calls[7].verdict == "look", calls[7].verdict)
        check("[3] each click prints one confirmation line", said("Light Leather ->") == 7, said("Light Leather ->"))
        check("[3] right-click on a chip opens the row menu, not a cycle",
            (function()
                local n = #calls
                local r = rowFor("Light Leather")
                clickChip(r, "RightButton")
                return #calls == n and _G.FacteurMenu and _G.FacteurMenu:IsShown() == true
            end)())

        -- Trade goods go to their own profession toon; anything else to the bank alt.
        local e = { itemID = 1, classID = 15, subclassID = 0 }
        local v1, t1 = ns.Main.NextVerdict(e, "keep", false)
        check("[3] a plain item's MAIL target is the bank alt", v1 == "mail" and t1 == "Coppergate", tostring(t1))
        local ore = { itemID = 2, classID = 7, subclassID = 7 }
        local v2, t2 = ns.Main.NextVerdict(ore, "keep", false)
        -- QM-023: no profession destination for a material any more -- a manual
        -- MAIL click goes where every other item's does.
        check("[3] a trade good's MAIL target is the bank alt too", v2 == "mail" and t2 == "Coppergate",
            tostring(t2))
        -- Never the toon you are on. QM-031: the bank alt is the only configured
        -- destination, so a remembered name of this toon must not become one.
        ns.db.known = ns.db.known or {}
        ns.db.known["Nocturne"] = true
        local v3, t3 = ns.Main.NextVerdict(ore, "keep", false)
        check("[3] ...but never the toon you are on (falls back to the bank alt)",
            v3 == "mail" and t3 == "Coppergate", tostring(t3))
        local full = {}
        local at = "keep"
        for _ = 1, 5 do
            local v = ns.Main.NextVerdict(e, at, false)
            full[#full + 1] = v
            at = v
        end
        check("[3] the full forward cycle is mail, auction, vendor, look, keep",
            table.concat(full, ",") == "mail,auction,vendor,look,keep", table.concat(full, ","))
        local back, bat = {}, "keep"
        for _ = 1, 5 do
            local v = ns.Main.NextVerdict(e, bat, true)
            back[#back + 1] = v
            bat = v
        end
        check("[3] the backward cycle is look, vendor, auction, mail, keep",
            table.concat(back, ",") == "look,vendor,auction,mail,keep", table.concat(back, ","))
    end

    -- ====================================== 3b no mail role: MAIL is skipped
    for _, scenario in ipairs({
        { "no role is configured", {} },
        { "the only role is the toon you are on", { bank = "Nocturne" } },
    }) do
        local ns = openWindow(files, EIGHT, scenario[2], false)
        capture()
        local calls = {}
        local real = ns.Judge.SetOverride
        ns.Judge.SetOverride = function(self, id, verdict, to)
            calls[#calls + 1] = { verdict = verdict, to = to }
            return real(self, id, verdict, to)
        end
        local mac = rowFor("Battered Trinket")
        check("[3b] (" .. scenario[1] .. ") the bound keep row starts on KEEP", mac and mac.__verdict == "keep")
        clickChip(mac)
        check("[3b] (" .. scenario[1] .. ") keep -> next skips MAIL and lands on AH",
            #calls == 1 and calls[1].verdict == "auction" and calls[1].to == nil, tostring(calls[1] and calls[1].verdict))
        check("[3b] (" .. scenario[1] .. ") it says so in chat", said("skips MAIL") == 1, said("skips MAIL"))
        shift = true
        clickChip(rowFor("Battered Trinket"))
        shift = false
        check("[3b] (" .. scenario[1] .. ") going back from AH skips MAIL and lands on KEEP",
            calls[2].verdict == "keep", tostring(calls[2] and calls[2].verdict))
        clickChip(rowFor("Battered Trinket"))
        check("[3b] (" .. scenario[1] .. ") the notice is said once, not on every click",
            said("skips MAIL") == 1, said("skips MAIL"))
        local mailed = false
        for _, c in ipairs(calls) do if c.verdict == "mail" then mailed = true end end
        check("[3b] (" .. scenario[1] .. ") no override was ever set to mail", not mailed)
        check("[3b] (" .. scenario[1] .. ") nothing is stored with a nil mail target",
            (function()
                for _, o in pairs(ns.db.overrides or {}) do
                    if o.verdict == "mail" and not o.to then return false end
                end
                return true
            end)())
    end

    -- ================================================================ 4 filter
    do
        local ns, reads = openWindow(files, EIGHT, ROLES, true)
        capture()
        local box = _G.FacteurFilterBox
        check("[4] the filter box exists, 180px wide", box ~= nil and rawget(box, "__size")[1] == 180)
        local verdictCalls = 0
        local realV = ns.Judge.Verdicts
        ns.Judge.Verdicts = function(self) verdictCalls = verdictCalls + 1 return realV(self) end
        local readsBefore = reads.info

        box:SetText("linen")
        box.__scripts.OnTextChanged(box, true)
        local rows = shownRows()
        local names = {}
        for _, r in ipairs(rows) do names[#names + 1] = text(r.label) end
        -- QM-017: the two matching stacks are one grouped row now.
        check("[4] typing 'linen' leaves the one grouped Linen row", #rows == 1
            and has(names[1], "Linen Cloth"), table.concat(names, " | "))
        check("[4] only the section that still has rows is drawn", sectionKeys(ns) == "auction=1", sectionKeys(ns))
        check("[4] typing does not rescan the bags", verdictCalls == 0 and reads.info == readsBefore,
            verdictCalls .. "/" .. (reads.info - readsBefore))
        local summary = ns.Main.LayoutInfo().summary
        check("[4] the summary keeps the whole-bag totals and adds what is shown",
            has(summary, "7 items") and has(summary, "keep 2") and has(summary, DOT .. " showing 1"), summary)

        box:SetText("LINEN ")
        box.__scripts.OnTextChanged(box, true)
        check("[4] the match ignores case and trailing space", #shownRows() == 1, #shownRows())
        box:SetText("zzzz")
        box.__scripts.OnTextChanged(box, true)
        check("[4] no match -> no rows, no sections", #shownRows() == 0 and #shownHeaders() == 0)
        check("[4] ...and the empty state says so", ns.Main.LayoutInfo().empty == "Nothing matches that filter",
            tostring(ns.Main.LayoutInfo().empty))
        box:SetText("")
        box.__scripts.OnTextChanged(box, true)
        check("[4] clearing the box restores all 7 rows", #shownRows() == 7, #shownRows())
        check("[4] ...and every section", sectionKeys(ns) == "keep=2 mail:Brigid=2 mail:Zephyrine=1 auction=1 vendor=1",
            sectionKeys(ns))
        check("[4] a pattern character in the box is matched literally", (function()
            box:SetText("%")
            box.__scripts.OnTextChanged(box, true)
            local n = #shownRows()
            box:SetText("")
            box.__scripts.OnTextChanged(box, true)
            return n == 0
        end)())

        -- Mute chips: dimmed, listed under "Muted", never hidden.
        local chips = ns.Main.filterChips
        local order = {}
        for _, v in ipairs({ "keep", "mail", "auction", "vendor", "look" }) do
            order[#order + 1] = text(chips[v].label)
        end
        check("[4] five chips in the filter row: KEEP MAIL AH VEND LOOK",
            table.concat(order, " ") == "|cff4dd44dKEEP|r |cffffd200MAIL|r |cff6bd999AH|r |cffa2a5a9VEND|r |cff7a7d82LOOK|r",
            table.concat(order, " "))
        chips.auction.__scripts.OnClick(chips.auction, "LeftButton")
        check("[4] muting AH keeps every row on screen", #shownRows() == 7, #shownRows())
        check("[4] the muted rows sit under a Muted header, last",
            sectionKeys(ns) == "keep=2 mail:Brigid=2 mail:Zephyrine=1 vendor=1 muted=1", sectionKeys(ns))
        local linen = rowFor("Linen Cloth")
        check("[4] a muted row is dimmed", linen and rawget(linen, "__alpha") and rawget(linen, "__alpha") < 0.6,
            linen and tostring(rawget(linen, "__alpha")))
        check("[4] a muted row still shows its real verdict chip",
            linen and has(text(linen.chip.label), "AH"))
        check("[4] a row that is not muted is full strength", rawget(rowFor("Tattered Rag"), "__alpha") == 1)
        check("[4] the muted chip is dimmed", rawget(chips.auction, "__alpha") < 0.6
            and rawget(chips.keep, "__alpha") == 1)
        check("[4] the Muted header says MUTED",
            has(text(headerFor("muted").chip.label), "MUTED") and text(headerFor("muted").label) == "Muted")
        -- 0.19.5: the bar files a muted verdict under "muted" instead of under its
        -- own name, so it can never advertise a section that is not drawn (the old
        -- check pinned the opposite: "AH 1" while no AH section existed).
        local mutedSummary = ns.Main.LayoutInfo().summary
        check("[4] the summary files a muted verdict under muted, not under AH",
            has(mutedSummary, "muted 1") and not has(mutedSummary, "AH 1"), mutedSummary)
        chips.auction.__scripts.OnClick(chips.auction, "LeftButton")
        check("[4] un-muting puts them back", sectionKeys(ns) == "keep=2 mail:Brigid=2 mail:Zephyrine=1 auction=1 vendor=1"
            and rawget(rowFor("Linen Cloth"), "__alpha") == 1, sectionKeys(ns))
        chips.mail.__scripts.OnClick(chips.mail, "LeftButton")
        check("[4] muting MAIL files every target's rows under the one Muted header",
            sectionKeys(ns) == "keep=2 auction=1 vendor=1 muted=3", sectionKeys(ns))
        chips.mail.__scripts.OnClick(chips.mail, "LeftButton")
        check("[4] mute is session-only", ns.db.muted == nil and ns.db.mutedVerdict == nil)
    end

    -- ============================================================ 5 empty states
    do
        -- Empty bags, no mailbox.
        local ns = openWindow(files, { [0] = {} }, ROLES, false)
        local win = _G.FacteurFrame
        check("[5] empty bags + no mailbox: the window still builds and shows", win and win:IsShown() == true)
        local info = ns.Main.LayoutInfo()
        check("[5] 'Bags are empty' is reachable (QM-014: no Rescan button to point at)",
            has(info.empty, "Bags are empty"), tostring(info.empty))
        check("[5] 'No mailbox open (Fill mail needs one)' is reachable",
            has(info.empty, "No mailbox open (Fill mail needs one)"), tostring(info.empty))
        local emptyFS
        for _, k in ipairs(kids(_G.FacteurScrollContent)) do
            if rawget(k, "__name") == "FacteurEmpty" then emptyFS = k end
        end
        check("[5] the text is on screen in the content area",
            emptyFS ~= nil and rawget(emptyFS, "__shown") == true and has(text(emptyFS), "Bags are empty"))
        check("[5] no rows and no headers are drawn", #shownRows() == 0 and #shownHeaders() == 0)
        check("[5] the summary reads 0 items", has(ns.Main.LayoutInfo().summary, "0 items"), info.summary)
        -- QM-037: nothing to mail means the CTA says so and stops offering
        -- itself (disabled, no accent) -- the reason is still one click away for
        -- a /fac mail that comes from a macro.
        check("[5] with nothing to mail the CTA says FILL MAIL, disabled, no accent",
            ns.Main.LayoutInfo().mailButton == "FILL MAIL"
            and ns.Main.LayoutInfo().mailEnabled == false,
            tostring(ns.Main.LayoutInfo().mailButton))

        -- A mailbox open: only the first line.
        _G.MailFrame = CreateFrame("Frame", "MailFrame")
        _G.MailFrame:Show()
        ns.Main.Refresh()
        check("[5] with a mailbox open the second line goes away",
            has(ns.Main.LayoutInfo().empty, "Bags are empty") and not has(ns.Main.LayoutInfo().empty, "No mailbox"),
            tostring(ns.Main.LayoutInfo().empty))
        _G.MailFrame:Hide()

        -- Items but nothing worth a price: no ~ total.
        local ns2 = openWindow(files, { [0] = { 1234, 3322 } }, ROLES, false)
        local s2 = ns2.Main.LayoutInfo().summary
        check("[5] no price in the AH/vendor piles -> no ~ total", not has(s2, "~"), s2)
        check("[5] two keeps read as 2 items", has(s2, "2 items") and has(s2, "keep 2"), s2)
        check("[5] empty state is blank while rows exist", ns2.Main.LayoutInfo().empty == nil)

        -- Unpriced vendor pile still totals (the rag is 40c at the vendor).
        local ns3 = openWindow(files, { [0] = { 7001 } }, ROLES, false)
        check("[5] a vendor pile with a sell price shows its total", has(ns3.Main.LayoutInfo().summary, "~40c"),
            ns3.Main.LayoutInfo().summary)
        check("[5] one item reads '1 item'", has(ns3.Main.LayoutInfo().summary, "1 item "), ns3.Main.LayoutInfo().summary)

        -- A garbage scan never breaks the window.
        local ns4 = openWindow(files, { [0] = { 1234 } }, ROLES, false)
        ns4.Judge.Verdicts = function() return { "junk", { verdict = {}, entry = "x" }, {} } end
        local okRef, errRef = pcall(ns4.Main.Refresh)
        check("[5] junk verdict rows still render without an error", okRef, errRef)
        ns4.Judge.Verdicts = function() error("scan boom") end
        local okRef2, errRef2 = pcall(ns4.Main.Refresh)
        check("[5] a scan that throws leaves an empty, working window", okRef2, errRef2)
    end

    -- =========================================================== 6 frame facts
    do
        local ns = openWindow(files, EIGHT, ROLES, true)
        -- QM-031: the row menu's "Mail to..." choices are the bank alt plus the
        -- names the player has used (the profession role boxes are gone).
        ns.db.known = ns.db.known or {}
        ns.db.known["Zephyrine"] = true
        local win = _G.FacteurFrame
        -- Open the row menu and the keep prompt too: they are created lazily.
        local row = rowFor("Light Leather")
        row.__scripts.OnMouseUp(row, "RightButton")
        local m = _G.FacteurMenu
        local labels = {}
        local keepBtn
        for _, kid in ipairs(kids(m)) do
            if kid.__kind == "Button" and kid:IsShown() then
                labels[#labels + 1] = kid.label:GetText()
                if kid.label:GetText() == "Keep N here..." then keepBtn = kid end
            end
        end
        local joined = table.concat(labels, "|")
        check("[6] the right-click menu still offers its choices",
            has(joined, "Keep it") and has(joined, "Keep N here...") and has(joined, "Mail to Coppergate (bank)")
            and has(joined, "Mail to Zephyrine") and has(joined, "Sell on the AH") and has(joined, "Vendor it")
            and has(joined, "Leave it"), joined)
        if keepBtn then keepBtn:Click() end
        check("[6] 'Keep N here...' still opens its prompt", _G.FacteurKeepPrompt
            and _G.FacteurKeepPrompt:IsShown() == true)
        local stray = {}
        for _, w in ipairs(created) do
            if w ~= win then
                local p, hops = rawget(w, "__parent"), 0
                local inside = false
                while p and hops < 20 do
                    if p == win then inside = true break end
                    p, hops = rawget(p, "__parent"), hops + 1
                end
                if not inside then stray[#stray + 1] = tostring(rawget(w, "__name") or rawget(w, "__kind")) end
            end
        end
        check("[6] every frame the window created is a descendant of the window",
            #stray == 0 and #created > 30, #created .. " created; stray: " .. table.concat(stray, ","))
        local esc = {}
        for _, n in ipairs(UISpecialFrames) do esc[n] = true end
        check("[6] ESC still closes the window", esc["FacteurFrame"] == true)
        -- 0.19.5: UISpecialFrames is not a stack -- CloseSpecialWindows() hides
        -- EVERY listed frame, so one ESC used to close the menu AND the window
        -- (with its selection). Popups are hidden by the window's OnHide instead.
        check("[6] ESC closes the window only (no popup in UISpecialFrames)", (function()
            return esc["FacteurMenu"] == nil
                and esc["FacteurKeepPrompt"] == nil
                and esc["FacteurBulkMailMenu"] == nil
        end)())
        check("[6] the scroll frame keeps its name",
            _G.FacteurScrollFrame ~= nil and _G.FacteurScrollContent ~= nil)
        row = rowFor("Light Leather")
        row.__scripts.OnMouseUp(row, "RightButton")
        check("[6] the menu is open before the window closes", m:IsShown() == true)
        win:Hide()
        check("[6] hiding the window closes the menu", m:IsShown() == false)
    end

    -- ================================================================ 7 buttons
    do
        local ns = openWindow(files, EIGHT, ROLES, true)
        capture()
        local CTA, ACT = ns.Skin.T.accent, ns.Skin.ACTION
        local cta, ghost
        for _, w in ipairs(created) do
            if rawget(w, "__kind") == "Button" and rawget(w, "__count") ~= nil then cta = w end
            if rawget(w, "__kind") == "Button" and rawget(w, "__qmGhost") then ghost = w end
        end
        check("[7] the footer draws the CTA and its ghost", cta ~= nil and ghost ~= nil)
        local footer = cta and rawget(cta, "__parent")
        check("[7] both controls hang on the same footer band",
            footer ~= nil and rawget(ghost or {}, "__parent") == footer)

        -- QM-037: the footer is two controls (CTA, then the ghost). Settings and
        -- Copy debug left it -- the tab bar is the door to Settings (QM-032) and
        -- Copy debug lives on that page (tabs/qm016 pin it there).
        local labels = {}
        for _, w in ipairs(created) do
            if rawget(w, "__kind") == "Button" and rawget(w, "__parent") == footer then
                labels[#labels + 1] = w.label and w.label:GetText() or "?"
            end
        end
        check("[7] the footer holds two controls, in order: the CTA, then the ghost",
            #labels == 2 and labels[1] == "FILL " .. DOT .. " 2" and labels[2] == "REFRESH",
            table.concat(labels, " | "))
        local stuck = {}
        for _, w in ipairs(created) do
            if rawget(w, "__kind") == "Button" then
                local t = w.label and w.label.GetText and w.label:GetText() or nil
                if t == "Settings" or t == "Copy debug" then stuck[#stuck + 1] = t end
            end
        end
        check("[7] no Settings button and no Copy debug button is built with the ITEMS tab",
            #stuck == 0, table.concat(stuck, " | "))

        -- QM-037: the count rides on the button -- it states the effect.
        check("[7] the CTA states its effect (FILL, the count, the recipient in the note)",
            cta and cta.label:GetText() == "FILL " .. DOT .. " 2"
            and ns.Main.LayoutInfo().footNote == "to Brigid " .. DOT .. " 2 items",
            (cta and cta.label:GetText() or "?") .. " / " .. tostring(ns.Main.LayoutInfo().footNote))

        -- The CTA is ONE filled accent rectangle, and the footer's only one.
        local bg = cta and rawget(cta, "bg")
        local vc = bg and rawget(bg, "__vc")
        check("[7] the CTA is an accent FILL at .75 (a rectangle, not an outline)",
            vc ~= nil and vc[1] == CTA[1] and vc[2] == CTA[2] and vc[3] == CTA[3]
            and math.abs(vc[4] - ACT.fill) < 1e-3,
            vc and table.concat({ vc[1], vc[2], vc[3], vc[4] }, ", "))
        local accentSurfaces = 0
        local function countAccent(w)
            for _, k in ipairs(kids(w)) do
                local v = rawget(k, "__vc")
                if v and v[1] == CTA[1] and v[2] == CTA[2] and v[3] == CTA[3] and (v[4] or 0) > 0.2 then
                    accentSurfaces = accentSurfaces + 1
                end
                countAccent(k)
            end
        end
        countAccent(footer)
        check("[7] ...and it is the only accent surface in the footer", accentSurfaces == 1,
            accentSurfaces)

        -- The ink on it: the accent's own near-black, full opacity.
        local ink = cta and rawget(cta.label, "__tc")
        check("[7] the CTA's text is near-black at full opacity (0.086 x the accent)",
            ink ~= nil and ink[4] == 1 and ink[1] < 0.13 and ink[2] < 0.13 and ink[3] < 0.13
            and math.abs(ink[1] - CTA[1] * 0.086) < 1e-3,
            ink and table.concat({ ink[1], ink[2], ink[3], ink[4] }, ", "))
        -- QM-061 re-pin: the CTA states its size in PHYSICAL pixels, so the
        -- string wears PhysPx(Skin.ACTION.size) and the letterspacing follows the
        -- size (em x size) instead of the retired 0.63 literal. This fixture has
        -- no C_CVar, so the live scale is 1 -- the numbers are 8 and 0.48.
        local ctaSize = ns.Skin.PhysPx(tonumber(ACT.size) or 8)
        local ctaEm = tonumber(ACT.em) or 0.06
        check("[7] the CTA label wears the 8 physical px size with .06em letterspacing",
            cta and cta.label.__font and math.abs(cta.label.__font[2] - ctaSize) < 1e-6
            and math.abs((rawget(cta.label, "__spacing") or 0) - ctaSize * ctaEm) < 1e-6,
            cta and cta.label.__font and tostring(cta.label.__font[2])
            or tostring(rawget(cta.label, "__spacing")))

        -- The ghost is the secondary style, and the CTA stands taller than it.
        local PA = ns.Skin.T.panelAlt
        local gDark, gw = false, 0
        local seenVc = {}
        for _, k in ipairs(kids(ghost or {})) do
            local v = rawget(k, "__vc")
            if v then
                seenVc[#seenVc + 1] = table.concat({ v[1], v[2], v[3], v[4] }, ",")
                if v[1] == PA[1] and v[2] == PA[2] and v[3] == PA[3]
                    and math.abs((v[4] or 0) - (PA[4] or 1)) < 1e-6 then gDark = true end
                if v[1] == 1 and v[2] == 1 and v[3] == 1 and math.abs((v[4] or 0) - 0.30) < 1e-6 then
                    gw = gw + 1
                end
            end
        end
        local gc = ghost and rawget(ghost.label, "__tc")
        check("[7] the ghost is dark fill + white .30 outline + white .70 text",
            gDark and gw >= 4 and gc ~= nil and math.abs(gc[4] - ACT.ghostInk) < 1e-6,
            table.concat(seenVc, " | ") .. " / " .. (gc and tostring(gc[4]) or "?"))
        check("[7] the CTA is taller than the ghost (32 vs 26)",
            rawget(cta, "__size")[2] > rawget(ghost, "__size")[2],
            rawget(cta, "__size")[2] .. " vs " .. rawget(ghost, "__size")[2])

        -- Hover .90, press .65, release back to .75.
        cta.__scripts.OnEnter(cta)
        check("[7] hover takes the fill to .90", math.abs(rawget(bg, "__vc")[4] - ACT.hover) < 1e-3,
            rawget(bg, "__vc")[4])
        cta.__scripts.OnMouseDown(cta)
        check("[7] press takes the fill to .65", math.abs(rawget(bg, "__vc")[4] - ACT.press) < 1e-3,
            rawget(bg, "__vc")[4])
        cta.__scripts.OnMouseUp(cta)
        cta.__scripts.OnLeave(cta)
        check("[7] leaving restores .75", math.abs(rawget(bg, "__vc")[4] - ACT.fill) < 1e-3,
            rawget(bg, "__vc")[4])

        -- The summary line cannot be pushed into: the CTA's width is fixed and the
        -- note is chained off the ghost, so a 3-digit count changes text, not
        -- geometry.
        local note = rawget(cta, "note")
        local widthBefore = rawget(cta, "__size")[1]
        local np = note and rawget(note, "__pts") or {}
        cta.label:SetText("FILL " .. DOT .. " 150")
        check("[7] a 3-digit count widens nothing and the note stays clear of the CTA",
            rawget(cta, "__size")[1] == widthBefore and #np == 2
            and np[1][1] == "LEFT" and np[1][2] == ghost and np[1][4] == 12
            and np[2][1] == "RIGHT" and np[2][2] == footer and np[2][4] == -16,
            tostring(widthBefore) .. " / " .. #np .. " points")

        -- QM-037: the CTA is the player's path to Fill Mail, unchanged.
        cta.__scripts.OnClick(cta)
        check("[7] Fill mail without a mailbox is refused with the reason", said("open a mailbox first") == 1,
            table.concat(chat, " / "))

        -- With a mailbox: it fills for the first section (Brigid), nothing else.
        local delivery
        ns.Mail.Fill = function(self, d) delivery = d return true end
        cta.__scripts.OnClick(cta)
        check("[7] Fill mail fills for the first Mail section (Brigid), not another pile",
            delivery and delivery.to == "Brigid" and #delivery.items == 2, delivery and (delivery.to .. "/" .. #delivery.items))
        local only = true
        for _, it in ipairs(delivery and delivery.items or {}) do
            if not (has(it.link, "Copper Ore") or has(it.link, "Tin Ore")) then only = false end
        end
        check("[7] ...with only that toon's stacks attached", only)
        delivery = nil
        SlashCmdList.FACTEUR("mail")
        check("[7] /fac mail goes through the same path", delivery and delivery.to == "Brigid")

        -- A bag with nothing to mail: the CTA turns itself off (QM-037) and the
        -- refusal is still in words for a /fac mail from a macro.
        local ns2 = openWindow(files, { [0] = { 1234 } }, ROLES, false)
        capture()
        local called = false
        ns2.Mail.Fill = function() called = true return true end
        local cta2
        for _, w in ipairs(created) do
            if rawget(w, "__kind") == "Button" and rawget(w, "__count") ~= nil then cta2 = w end
        end
        check("[7] with nothing to mail the CTA is disabled (not clickable)",
            cta2 ~= nil and cta2:IsEnabled() == false, cta2 and tostring(cta2:IsEnabled()))
        local v2 = cta2 and rawget(rawget(cta2, "bg"), "__vc")
        check("[7] ...its surface drops the accent for white .11",
            v2 ~= nil and v2[1] == 1 and v2[2] == 1 and v2[3] == 1
            and math.abs(v2[4] - ACT.off) < 1e-3, v2 and v2[4])
        local ink2 = cta2 and rawget(cta2.label, "__tc")
        check("[7] ...and its ink is white .41",
            ink2 ~= nil and math.abs(ink2[4] - ACT.offInk) < 1e-3, ink2 and ink2[4])
        if cta2 then cta2:Click() end
        check("[7] ...a click on the disabled CTA fills nothing", not called, tostring(called))
        SlashCmdList.FACTEUR("mail")
        check("[7] ...while /fac mail still says why in chat", said("Nothing to mail right now.") >= 1,
            table.concat(chat, " / "))

        -- Tooltip: the mailbox note.
        local ns3 = openWindow(files, EIGHT, ROLES, true)
        local tips = {}
        local cta3
        for _, w in ipairs(created) do
            if rawget(w, "__kind") == "Button" and rawget(w, "__count") ~= nil then cta3 = w end
        end
        local savedAdd = _G.GameTooltip.AddLine
        _G.GameTooltip.AddLine = function(self, line) tips[#tips + 1] = line end
        if cta3 then cta3.__scripts.OnEnter(cta3) end
        _G.GameTooltip.AddLine = savedAdd
        check("[7] the Fill mail tooltip carries 'No mailbox open (Fill mail needs one)' when it is closed",
            has(table.concat(tips, "|"), "No mailbox open (Fill mail needs one)"), table.concat(tips, "|"))
    end

    -- ====================================== 8 priority: keep-cap + overrides
    do
        local ns = openWindow(files, EIGHT, ROLES, true)
        capture()
        -- A chip click on an item with an existing override walks from that verdict.
        ns.Judge:SetOverride(1234, "vendor")
        ns.Main.Refresh()
        local mac = rowFor("Battered Trinket")
        check("[8] an overridden item reports its override as the current verdict", mac and mac.__verdict == "vendor")
        clickChip(mac)
        check("[8] the click continues from the override (VEND -> LOOK)", ns.db.overrides[1234].verdict == "look",
            ns.db.overrides[1234].verdict)
        check("[8] the override is stored per item in FacteurDB", _G.FacteurDB.overrides[1234] ~= nil)
    end

    -- ================================================== 9 /fac debug reports it
    do
        -- Never opened: says so, and does not draw anything itself.
        reset()
        installBags(EIGHT)
        installPrices()
        local ns0 = loadFresh(files)
        for key, toon in pairs(ROLES) do ns0.Alts:Set(key, toon) end
        local text0 = ns0.Debug.Build()
        check("[9] /fac debug has a 'sections' line, between verdicts and prices",
            (function()
                local a = text0:find("\nverdicts   :", 1, true)
                local b = text0:find("\nsections   :", 1, true)
                local c = text0:find("\nprices     :", 1, true)
                return a and b and c and a < b and b < c
            end)(), text0)
        check("[9] before the window is ever drawn it says so",
            has(text0, "sections   : (window not drawn yet - open /fac)"), text0:match("sections   : ([^\n]*)"))
        check("[9] building the dump did not create the window", _G.FacteurFrame == nil)

        local ns = openWindow(files, EIGHT, ROLES, true)
        local text = ns.Debug.Build()
        check("[9] after a draw: one count per section, in display order",
            has(text, "sections   : keep 2, mail:Brigid 2, mail:Zephyrine 1, auction 1, vendor 1 (rows drawn=7)"),
            text:match("sections   : ([^\n]*)"))
        check("[9] ...with folds, mutes and the filter on the next line",
            has(text, "folded=none muted=none filter=none"), text)
        check("[9] ...and the window's summary line", has(text, "window: 7 items " .. DOT .. " keep 2 "), text)

        headerFor("keep").__scripts.OnClick(headerFor("keep"))
        ns.Main.filterChips.vendor.__scripts.OnClick(ns.Main.filterChips.vendor, "LeftButton")
        local box = _G.FacteurFilterBox
        box:SetText("o")
        box.__scripts.OnTextChanged(box, true)
        local t2 = ns.Debug.Build()
        check("[9] a fold, a mute and a filter all show up",
            has(t2, "folded=keep muted=vendor filter=\"o\""), t2:match("folded=[^\n]*"))
        check("[9] a folded section keeps its count, its rows are not drawn; the filter narrows the counts",
            has(t2, "sections   : keep 1, mail:Brigid 2, auction 1 (rows drawn=3)"), t2:match("sections   : ([^\n]*)"))

        -- Reading the dump moves nothing: not the bag reads, not the draw.
        local verdictCalls, layoutBefore = 0, ns.Main.LayoutInfo()
        local realV = ns.Judge.Verdicts
        ns.Judge.Verdicts = function(self) verdictCalls = verdictCalls + 1 return realV(self) end
        ns.Debug.Build()
        check("[9] the dump does not rescan or redraw", verdictCalls == 0 and ns.Main.LayoutInfo() == layoutBefore)

        -- Chat gets the section line too.
        capture()
        ns.Debug.Run()
        check("[9] /fac debug in chat carries the section counts", said("sections   : keep 2") >= 1
            or said("sections") >= 1, table.concat(chat, " / "))

        -- A window that throws while being read cannot take the dump down.
        ns.Main.LayoutInfo = function() error("layout boom") end
        local okB, t3 = pcall(ns.Debug.Build)
        check("[9] a failing LayoutInfo still leaves a complete dump",
            okB and has(t3, "<section failed:") and has(t3, "=== end ==="), tostring(t3))
    end

    -- ============================================ 10 the card's 58-item bag
    do
        -- QM-023 re-pin: the card's old example read "18 to the bank alt, 13 to
        -- the blacksmith". Neither exists any more -- the materials are sold, so
        -- the same bag is 12 keep, 4 AH, 6 vendor and 36 left alone (13 ore + 18
        -- cloth with no price yet + 5 uncached).
        local bag, nextId, packed = {}, 30000, { ";" }
        local function addItems(n, proto, extra)
            for _ = 1, n do
                nextId = nextId + 1
                local it = {}
                for k, v in pairs(proto) do it[k] = v end
                it.name = proto.name .. " " .. nextId
                ITEMS[nextId] = it
                bag[#bag + 1] = nextId
                if extra then extra(nextId) end
            end
        end
        -- QM-034 re-pin: the card's 12 "quest things" are never drawn now, and
        -- this bag is about the 58-row layout/counts, so they are 12 bound
        -- trinkets -- same 12 keep rows, same sections (the quest rule itself
        -- is pinned in qm016.lua).
        addItems(12, { name = "Bound Thing", classID = 15, sub = 0, ilvl = 1, q = 1, sell = 4, bind = 1 })
        addItems(13, { name = "Rich Ore", classID = 7, sub = 7, ilvl = 1, q = 1, sell = 1 })
        addItems(18, { name = "Spare Cloth", classID = 7, sub = 5, ilvl = 1, q = 1, sell = 1 })
        addItems(4, { name = "Fine Silk", classID = 7, sub = 5, ilvl = 1, q = 2, sell = 1 },
            function(id) packed[#packed + 1] = id .. ":1:100000:?=1;" end)
        addItems(6, { name = "Old Rag", classID = 15, sub = 0, ilvl = 1, q = 0, sell = 40 })
        addItems(5, { name = "Odd Thing", classID = 15, sub = 0, ilvl = 1, q = 1, sell = 5, uncached = true })
        check("[10] fixture: 58 stacks", #bag == 58, #bag)

        reset()
        override("IsShiftKeyDown", function() return shift end)
        installBags({ [0] = bag })
        override("CraftersJournalDB", { track = { ["gm14-Alliance"] = {
            v = 3, time = 1795821523, packed = table.concat(packed) } } })
        local ns = loadFresh(files)
        for key, toon in pairs(ROLES) do ns.Alts:Set(key, toon) end
        -- QM-034: quest items are never drawn, and the fold/count cases here
        -- need all four sections present -- the 12 keep rows are bound trinkets.
        instrument()
        local okOpen, errOpen = pcall(ns.Main.Toggle, ns.Main)
        check("[10] 58 items: the window builds and draws", okOpen, errOpen)
        local info = ns.Main.LayoutInfo()
        check("[10] 4 sections: Keep, AH, Vendor, Look (materials are not routed anywhere)",
            sectionKeys(ns) == "keep=12 auction=4 vendor=6 look=36", sectionKeys(ns))
        -- 4 Fine Silk at 100000c each, minus the 5% cut = 95000c each; 6 rags at 40c each.
        -- QM-029 re-pin: those 4 AH stacks are mailed to the bank alt now, so
        -- "mail 4 (Coppergate 4)" beside "AH 4" -- the same rows, two facts.
        check("[10] the summary is the card's line, with the total",
            info.summary == "58 items " .. DOT .. " keep 12 " .. DOT .. " mail 4 (Coppergate 4) " .. DOT
            .. " AH 4 " .. DOT .. " vendor 6 " .. DOT .. " look 36 " .. DOT .. " ~38g 2s", info.summary)
        check("[10] the AH piles ride the Fill: the button states the count, the note the toon",
            info.mailButton == "FILL " .. DOT .. " 4"
            and info.footNote == "to Coppergate " .. DOT .. " 4 items",
            tostring(info.mailButton) .. " / " .. tostring(info.footNote))
        check("[10] all 58 rows are drawn", #shownRows() == 58, #shownRows())
        -- Fold everything: no row left, headers stay, and nothing errors.
        for _, h in ipairs(shownHeaders()) do h.__scripts.OnClick(h) end
        check("[10] folding every section leaves 4 headers and 0 rows", #shownRows() == 0 and #shownHeaders() == 4,
            #shownRows() .. "/" .. #shownHeaders())
        for _, h in ipairs(shownHeaders()) do h.__scripts.OnClick(h) end
        check("[10] unfolding brings all 58 back", #shownRows() == 58, #shownRows())
        -- Filter down and back: the pool shrinks and regrows without a stray row.
        local box = _G.FacteurFilterBox
        box:SetText("ore")
        box.__scripts.OnTextChanged(box, true)
        check("[10] 'ore' leaves only the 13 ore rows (Spare Cloth, Fine Silk... do not match)",
            #shownRows() == 13 and sectionKeys(ns) == "look=13", #shownRows() .. " " .. sectionKeys(ns))
        local visible = 0
        for _, k in ipairs(kids(_G.FacteurScrollContent)) do
            if rawget(k, "__entry") and rawget(k, "__shown") then visible = visible + 1 end
        end
        check("[10] pooled rows beyond the match are hidden, not left on screen", visible == 13, visible)
        box:SetText("")
        box.__scripts.OnTextChanged(box, true)
        check("[10] clearing the filter restores 58", #shownRows() == 58, #shownRows())
        -- A chip click on a stack in a 58-row list moves exactly that item.
        local silk = rowFor("Fine Silk")
        local itemId = silk.__entry.itemID
        capture()
        clickChip(silk)
        check("[10] AH -> VEND moves that one item and nothing else",
            sectionKeys(ns) == "keep=12 auction=3 vendor=7 look=36"
            and ns.db.overrides[itemId].verdict == "vendor", sectionKeys(ns))
    end

    out(("\n%d passed, %d failure(s)"):format(passes, failures))
    if failures > 0 then error("ux1 failures: " .. failures) end
end

_G.RUN = run
