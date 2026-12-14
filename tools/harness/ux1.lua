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
    -- QM-103: an UNBOUND keep row (no value, so the ladder keeps it) -- the
    -- "MAIL is skipped" cycle cannot be driven on a bound item any more, because
    -- an AH override for one is refused at write time (the route is a mail).
    [1235] = { name = "Broken Charm", classID = 15, sub = 0, ilvl = 1, q = 1, sell = 0 },
    [9999] = { name = "Mystery Thing", classID = 15, sub = 0, ilvl = 1, q = 1, sell = 0, uncached = true },
    -- QM-095: the long-name fixture and the floor item section [17] draws.
    -- Truncate's name cap is 38 characters, so a name longer than that ends in
    -- "..." at EVERY scale and could never be "whole at 1.0": the fixture is the
    -- longest name Truncate leaves alone (38), which only the measured fit cuts.
    [765] = { name = "Silverleaf", classID = 7, sub = 9, ilvl = 1, q = 1, sell = 10 },
    [9501] = { name = "Everburning Superior Healing Potion of", classID = 7, sub = 5, ilvl = 1, q = 2, sell = 40 },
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

--- Auctionator's price table: Linen Cloth at 5g each (see harness.lua).
local function installPrices()
    override("Auctionator", InstallAuctionator({ prices = { ["2589"] = 50000 } }))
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
        w.CreateTexture = function(self, n, layer, tmpl)
            local t = ct(self, n, layer, tmpl)
            -- QM-071: the draw layer, recorded -- "the accent is on the BORDER
            -- and nowhere else" needs to know which texture is which.
            rawset(t, "__layer", layer)
            t.SetVertexColor = function(s, r, g, b, a) rawset(s, "__vc", { r, g, b, a }) end
            t.SetSize = function(s, ww, hh) rawset(s, "__size", { ww, hh }) end
            -- QM-095: a wash that fills its frame says so through SetAllPoints.
            t.SetAllPoints = function(s, rel) rawset(s, "__all", rel or rawget(s, "__parent")) end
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
        -- QM-197: record the size AND run the stub's own handler, so the frame
        -- keeps __w/__h (GetWidth answers the new size) and OnSizeChanged fires
        -- exactly as the client fires it -- the resize block drives that path.
        local stubSetSize = w.SetSize
        w.SetSize = function(s, ww, hh)
            rawset(s, "__size", { ww, hh })
            stubSetSize(s, ww, hh)
        end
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
--- QM-088: `keepFolds` opens the window and leaves the fold default ALONE (every
--- header folded except LOOK); without it the suite clicks the sections open the
--- way a player would, because the older blocks are about what the list draws.
local shift = false          -- what IsShiftKeyDown() answers
local bootFrames             -- QM-088: frames created at LOAD (the boot frame's OnEvent)
local scaleCvar             -- QM-095: nil = the stub's own answer; a string = C_CVar uiScale
local function openWindow(files, contents, roles, withPrices, keepFolds, resizeOn)
    reset()
    override("IsShiftKeyDown", function() return shift end)
    -- Skin.Scale caches per load, so a scale is set BEFORE the files load and
    -- the window is re-opened for every scale (ctafit.lua does the same).
    if scaleCvar then
        override("C_CVar", { GetCVar = function(name)
            if name == "uiScale" then return scaleCvar end
            return nil
        end })
    end
    local reads = installBags(contents)
    if withPrices then installPrices() end
    -- QM-010/QM-088: the mailbox events are delivered by the frame the addon
    -- creates at load, so that frame has to be caught while the files load (the
    -- widget instrument below runs after). Recording stops once loading ends.
    bootFrames = {}
    do
        local baseCreate = _G.CreateFrame
        override("CreateFrame", function(kind, name, parent, template)
            local w = baseCreate(kind, name, parent, template)
            bootFrames[#bootFrames + 1] = w
            return w
        end)
    end
    local ns = loadFresh(files)
    -- QM-232: the resize path is behind ns.db.flags.resize (OFF unless exactly
    -- true). Only the QM-197 block [18] asks for it; every other block runs the
    -- shipped default. qm232.lua pins both sides of the switch.
    if resizeOn then
        ns.db.flags = ns.db.flags or {}
        ns.db.flags.resize = true
    end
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
    if not keepFolds then OpenEverySection(ns) end
    return ns, reads
end

local function clickChip(row, button)
    row.chip.__scripts.OnClick(row.chip, button or "LeftButton")
end

--- QM-010/QM-088: deliver an event the way the client does -- to every frame
--- that declared an OnEvent script (the addon's own boot frame).
local function fireEvent(event)
    local fired = 0
    for _, f in ipairs(bootFrames or {}) do
        local cb = f.__scripts and f.__scripts.OnEvent
        if cb then pcall(cb, f, event); fired = fired + 1 end
    end
    return fired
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
        -- QM-091 re-pin: on a regular toon the priced AH row IS mail to the
        -- bank alt (Coppergate), so it merges into that toon's Mail section --
        -- one header, one count, and the target list already named it.
        check("[1] sections in the required order, with the right counts",
            sectionKeys(ns) == "keep=2 mail:Brigid=2 mail:Coppergate=1 mail:Zephyrine=1 vendor=1",
            sectionKeys(ns))
        local labels = {}
        for _, h in ipairs(shownHeaders()) do labels[#labels + 1] = text(h.label) .. text(h.count) end
        check("[1] header rows read label + count, in that order",
            table.concat(labels, " | ") == "Keep(2) | Mail to Brigid(2) | Mail to Coppergate(1) | Mail to Zephyrine(1) | Vendor(1)",
            table.concat(labels, " | "))
        check("[1] the mail sections are sorted by item count, biggest first",
            info.sections[2].to == "Brigid" and info.sections[2].count == 2
            and info.sections[3].to == "Coppergate" and info.sections[3].count == 1
            and info.sections[4].to == "Zephyrine" and info.sections[4].count == 1,
            info.sections[2].to .. "/" .. info.sections[3].to .. "/" .. info.sections[4].to)
        check("[1] each header carries the verdict chip (TAG in COLOR)",
            has(text(headerFor("keep").chip.label), "|cff4dd44dKEEP|r")
            and has(text(headerFor("mail:Brigid").chip.label), "|cffffd200MAIL|r")
            and has(text(headerFor("vendor").chip.label), "|cffa2a5a9VEND|r"))
        -- QM-091: the merged header's chip is the section's ACTION (MAIL), and
        -- no "Auction house" header is drawn here -- the row's own chip still
        -- reads AH, which is how the two facts stay distinguishable.
        check("[1] the AH row rides the bank alt's MAIL header; no Auction house header",
            headerFor("auction") == nil
            and text(rowFor("Linen Cloth").chip.label) == "|cff6bd999AH|r",
            text(rowFor("Linen Cloth").chip.label))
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
        -- QM-247: the summary line reports the ITEMS list, so it is parented to
        -- the items page now (it used to sit on the window and show through
        -- every other tab as soon as the fade was under 100 %).
        for _, k in ipairs(kids(_G.FacteurItemsPage)) do
            if rawget(k, "__name") == "FacteurSummary" then summaryFS = k end
        end
        local summary = text(summaryFS)
        check("[1] the summary bar is a FontString on the items page", summaryFS ~= nil)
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

        -- Light Leather: mail (Zephyrine) -> AH -> DE -> VEND -> LOOK -> KEEP -> MAIL
        -- QM-093: the chip cycle carries DISENCHANT between AH and VEND. No
        -- enchanter is set in this fixture, so the click is "disenchant here"
        -- (to = nil) and the row gets a Disenchant header of its own.
        local leather = rowFor("Light Leather")
        check("[3] the leather starts under Mail to Zephyrine",
            leather and leather.__verdict == "mail" and leather.__to == "Zephyrine")
        clickChip(leather)
        check("[3] a left click calls Judge:SetOverride with the next verdict (AH)",
            #calls == 1 and calls[1].id == 2318 and calls[1].verdict == "auction" and calls[1].to == nil,
            #calls .. ":" .. tostring(calls[1] and calls[1].verdict))
        -- QM-091: an item overridden to auction on a regular toon is mailed to
        -- the bank alt, so it lands in that toon's Mail section beside the priced
        -- Linen row -- Light Leather's own verdict stays auction.
        check("[3] the item moved into the bank alt's Mail section on that Refresh",
            sectionKeys(ns) == "keep=2 mail:Brigid=2 mail:Coppergate=2 vendor=1", sectionKeys(ns))
        check("[3] the chip now reads AH", has(text(rowFor("Light Leather").chip.label), "AH"))
        clickChip(rowFor("Light Leather"))
        check("[3] AH walks on to DISENCHANT (no enchanter set: disenchant here)",
            calls[2].verdict == "disenchant" and calls[2].to == nil,
            tostring(calls[2].verdict) .. "/" .. tostring(calls[2].to))
        check("[3] ...and the row is drawn under its own Disenchant header",
            sectionKeys(ns) == "keep=2 mail:Brigid=2 mail:Coppergate=1 disenchant=1 vendor=1",
            sectionKeys(ns))
        check("[3] the chip now reads DE", has(text(rowFor("Light Leather").chip.label), "DE"),
            text(rowFor("Light Leather").chip.label))
        clickChip(rowFor("Light Leather"))
        clickChip(rowFor("Light Leather"))
        check("[3] two more clicks walk VEND then LOOK",
            calls[3].verdict == "vendor" and calls[4].verdict == "look",
            tostring(calls[3].verdict) .. "," .. tostring(calls[4].verdict))
        check("[3] the Look section appears, last", has(sectionKeys(ns), "vendor=1 look=1"), sectionKeys(ns))
        clickChip(rowFor("Light Leather"))
        check("[3] LOOK wraps around to KEEP", calls[5].verdict == "keep", calls[5].verdict)
        clickChip(rowFor("Light Leather"))
        check("[3] KEEP goes to MAIL with a target (the bank alt: no profession route)",
            calls[6].verdict == "mail" and calls[6].to == "Coppergate",
            tostring(calls[6].verdict) .. "/" .. tostring(calls[6].to))
        shift = true
        clickChip(rowFor("Light Leather"))
        shift = false
        check("[3] shift-click goes backwards (MAIL -> KEEP)", calls[7].verdict == "keep", calls[7].verdict)
        shift = true
        clickChip(rowFor("Light Leather"))
        shift = false
        check("[3] shift-click again goes KEEP -> LOOK", calls[8].verdict == "look", calls[8].verdict)
        check("[3] each click prints one confirmation line", said("Light Leather ->") == 8,
            said("Light Leather ->"))
        check("[3] right-click on a chip opens the row menu, not a cycle",
            (function()
                local n = #calls
                local r = rowFor("Light Leather")
                clickChip(r, "RightButton")
                return #calls == n and _G.FacteurMenu and _G.FacteurMenu:IsShown() == true
            end)())

        -- QM-023/QM-031: no trade good has a profession destination any more --
        -- a manual MAIL click goes where every other item's does (the bank alt).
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
        for _ = 1, 6 do
            local v = ns.Main.NextVerdict(e, at, false)
            full[#full + 1] = v
            at = v
        end
        -- QM-093: the cycle gained DISENCHANT between AH and VEND.
        check("[3] the full forward cycle is mail, auction, disenchant, vendor, look, keep",
            table.concat(full, ",") == "mail,auction,disenchant,vendor,look,keep", table.concat(full, ","))
        local back, bat = {}, "keep"
        for _ = 1, 6 do
            local v = ns.Main.NextVerdict(e, bat, true)
            back[#back + 1] = v
            bat = v
        end
        check("[3] the backward cycle is look, vendor, disenchant, auction, mail, keep",
            table.concat(back, ",") == "look,vendor,disenchant,auction,mail,keep", table.concat(back, ","))
    end

    -- ====================================== 3b no mail role: MAIL is skipped
    -- QM-103: an AH override is a mail to the bank alt, so a BOUND row refuses it
    -- at write time. The cycle is driven on an unbound keep row (1235) instead:
    -- the rule under test is MAIL being skipped, not the item's bind state.
    local NINE = { [0] = { 1234, 3322, 2318, 2770, 2771, 2589, 2589, 7001, 1235 } }
    for _, scenario in ipairs({
        { "no role is configured", {} },
        { "the only role is the toon you are on", { bank = "Nocturne" } },
    }) do
        local ns = openWindow(files, NINE, scenario[2], false)
        capture()
        local calls = {}
        local real = ns.Judge.SetOverride
        ns.Judge.SetOverride = function(self, id, verdict, to)
            calls[#calls + 1] = { verdict = verdict, to = to }
            return real(self, id, verdict, to)
        end
        local mac = rowFor("Broken Charm")
        check("[3b] (" .. scenario[1] .. ") the unbound keep row starts on KEEP", mac and mac.__verdict == "keep")
        clickChip(mac)
        check("[3b] (" .. scenario[1] .. ") keep -> next skips MAIL and lands on AH",
            #calls == 1 and calls[1].verdict == "auction" and calls[1].to == nil, tostring(calls[1] and calls[1].verdict))
        check("[3b] (" .. scenario[1] .. ") it says so in chat", said("skips MAIL") == 1, said("skips MAIL"))
        shift = true
        clickChip(rowFor("Broken Charm"))
        shift = false
        check("[3b] (" .. scenario[1] .. ") going back from AH skips MAIL and lands on KEEP",
            calls[2].verdict == "keep", tostring(calls[2] and calls[2].verdict))
        clickChip(rowFor("Broken Charm"))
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
        -- QM-091: the one matching row is the AH-priced Linen, which rides the
        -- bank alt's Mail header here.
        check("[4] only the section that still has rows is drawn", sectionKeys(ns) == "mail:Coppergate=1", sectionKeys(ns))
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
        check("[4] ...and every section", sectionKeys(ns) == "keep=2 mail:Brigid=2 mail:Coppergate=1 mail:Zephyrine=1 vendor=1",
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
        check("[4] un-muting puts them back", sectionKeys(ns) == "keep=2 mail:Brigid=2 mail:Coppergate=1 mail:Zephyrine=1 vendor=1"
            and rawget(rowFor("Linen Cloth"), "__alpha") == 1, sectionKeys(ns))
        chips.mail.__scripts.OnClick(chips.mail, "LeftButton")
        -- QM-091: muting MAIL honours the ROW's verdict -- the three mail rows go
        -- to Muted, while the routed AH row keeps its Mail to Coppergate header
        -- (mixedAuction=1: it is still an auction row, so MAIL is not its class).
        check("[4] muting MAIL files every mail row under Muted; the routed AH row stays",
            sectionKeys(ns) == "keep=2 mail:Coppergate=1 vendor=1 muted=3"
            and (function()
                for _, s in ipairs(ns.Main.LayoutInfo().sections) do
                    if s.key == "mail:Coppergate" then return s.mixedAuction == 1 and s.count == 1 end
                end
                return false
            end)(), sectionKeys(ns))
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
        -- Model two real window positions to prove the menu stays in the Facteur
        -- window, left-aligned to the row, and moves above when below is short.
        local row = rowFor("Light Leather")
        local winTop, winBottom, winLeft, winRight = 500, 0, 0, 620
        local rowTop, rowBottom, rowLeft, rowRight = 300, 270, 14, 606
        rawset(win, "GetTop", function() return winTop end)
        rawset(win, "GetBottom", function() return winBottom end)
        rawset(win, "GetLeft", function() return winLeft end)
        rawset(win, "GetRight", function() return winRight end)
        rawset(row, "GetTop", function() return rowTop end)
        rawset(row, "GetBottom", function() return rowBottom end)
        rawset(row, "GetLeft", function() return rowLeft end)
        rawset(row, "GetRight", function() return rowRight end)
        row.__scripts.OnMouseUp(row, "RightButton")
        local m = _G.FacteurMenu
        local function menuPlacement(expectedPoint, expectedParent, expectedRelPoint, top, bottom)
            local p = rawget(m, "__pts") and rawget(m, "__pts")[1]
            local size = rawget(m, "__size")
            local w, h = size and size[1] or 0, size and size[2] or 0
            local aligned = p and p[1] == expectedPoint and p[2] == expectedParent
                and p[3] == expectedRelPoint and p[4] == 0
            local contained
            if expectedParent == row and expectedPoint == "TOPLEFT" then
                contained = bottom - 4 - h >= winBottom
                    and rowLeft >= winLeft and rowLeft + w <= winRight
            elseif expectedParent == row and expectedPoint == "BOTTOMLEFT" then
                contained = top + 4 + h <= winTop
                    and rowLeft >= winLeft and rowLeft + w <= winRight
            elseif expectedParent == win and expectedPoint == "TOPLEFT" then
                contained = winTop - h >= winBottom and (p[4] or 0) == rowLeft - winLeft
                    and (p[4] or 0) + w <= winRight - winLeft
            elseif expectedParent == win and expectedPoint == "BOTTOMLEFT" then
                contained = bottom + h <= winTop and (p[4] or 0) == rowLeft - winLeft
                    and (p[4] or 0) + w <= winRight - winLeft
            end
            return aligned and contained, p and table.concat({ tostring(p[1]), tostring(p[3]),
                tostring(p[4]), tostring(p[5]), "h=" .. tostring(h),
                "row=" .. tostring(top) .. "/" .. tostring(bottom) }, ",")
        end
        local belowOK, belowDetail = menuPlacement("TOPLEFT", row, "BOTTOMLEFT", rowTop, rowBottom)
        check("[6] row menu is left-aligned below the row when there is room and contained",
            belowOK, belowDetail)
        -- Near the lower edge, below lacks room but the upper side still fits.
        -- QM-199: the menu lost its `Everyone needs` entry, so it is SHORTER
        -- (measured 206): the row has to sit lower before "below" runs out of
        -- window. 200/170 puts 170 - 4 - 206 below the window's bottom.
        rowTop, rowBottom = 200, 170
        row.__scripts.OnMouseUp(row, "RightButton")
        local aboveOK, aboveDetail = menuPlacement("BOTTOMLEFT", row, "TOPLEFT", rowTop, rowBottom)
        check("[6] row menu flips above when below lacks room and remains contained",
            aboveOK, aboveDetail)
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
        check("[6] ...and no longer offers the retired everyone-floor entry",
            not has(joined, "Everyone needs"), joined)
        if keepBtn then keepBtn:Click() end
        check("[6] 'Keep N here...' still opens its prompt", _G.FacteurKeepPrompt
            and _G.FacteurKeepPrompt:IsShown() == true)
        local stray = {}
        -- QM-211: ONE named exception. The floating collapse mark is parented to
        -- UIParent on purpose -- a child of the window is taken down by the very
        -- `frame:Hide()` the mark exists to outlive -- so it may not be a
        -- descendant. It is allowed by NAME and only while it is HIDDEN (the
        -- window is up here): a renamed stray, a second one, or this one caught
        -- on screen still fails the check.
        local QM211_UI_PARENT = { FacteurCollapseButton = true }
        -- QM-226: one more exception, of a different kind -- the drag WATCHER.
        -- It hangs off UIParent because it has to tick while the collapse mark is
        -- up (the window is hidden then); it draws nothing, takes no mouse and
        -- carries no name, and it is the SAME helper that promotes a row's
        -- sub-4px press. Allowed by identity (ns.Main.dragWatcher), never by a
        -- name a stray could borrow.
        local helper = type(ns) == "table" and type(ns.Main) == "table"
            and ns.Main.dragWatcher or nil
        for _, w in ipairs(created) do
            if w ~= win then
                local p, hops = rawget(w, "__parent"), 0
                local inside = false
                while p and hops < 20 do
                    if p == win then inside = true break end
                    p, hops = rawget(p, "__parent"), hops + 1
                end
                local name = tostring(rawget(w, "__name") or rawget(w, "__kind"))
                local allowed = (QM211_UI_PARENT[name] == true
                    and type(w.IsShown) == "function" and w:IsShown() == false)
                    or w == helper
                if not inside and not allowed then stray[#stray + 1] = name end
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

        -- QM-071: the CTA is the ghost with an accent BORDER -- one button shape
        -- in the footer, the primary signalled by colour. The filled accent
        -- rectangle is gone, and the player asked for it by name.
        local function edgesOf(w)
            local list = {}
            for _, k in ipairs(kids(w or {})) do
                if rawget(k, "__layer") == "BORDER" then list[#list + 1] = k end
            end
            return list
        end
        local function borderAlpha(w)
            local e = edgesOf(w)
            return #e > 0 and rawget(e[1], "__vc") and rawget(e[1], "__vc")[4] or nil, #e
        end
        local ctaEdges = edgesOf(cta)
        local ctaBorder = ctaEdges[1] and rawget(ctaEdges[1], "__vc")
        check("[7] the CTA's border is the accent at .75 -- four edges, one colour",
            #ctaEdges == 4 and ctaBorder ~= nil
            and ctaBorder[1] == CTA[1] and ctaBorder[2] == CTA[2] and ctaBorder[3] == CTA[3]
            and math.abs(ctaBorder[4] - ACT.fill) < 1e-3,
            (#ctaEdges) .. " edges / " .. (ctaBorder and table.concat({ ctaBorder[1], ctaBorder[2], ctaBorder[3], ctaBorder[4] }, ", ") or "nil"))
        -- ...and NOTHING behind it is an accent fill: the removed rectangle.
        local surfaces, accentSurfaces = 0, 0
        local function walkTextures(w)
            for _, k in ipairs(kids(w)) do
                local v = rawget(k, "__vc")
                if v and rawget(k, "__layer") == "BACKGROUND" then
                    surfaces = surfaces + 1
                    if v[1] == CTA[1] and v[2] == CTA[2] and v[3] == CTA[3] and (v[4] or 0) > 0.2 then
                        accentSurfaces = accentSurfaces + 1
                    end
                end
                walkTextures(k)
            end
        end
        walkTextures(footer)
        check("[7] no filled accent surface anywhere in the footer (the thing QM-071 removed)",
            accentSurfaces == 0 and surfaces >= 2, accentSurfaces .. " of " .. surfaces)
        local ctaBg
        for _, k in ipairs(kids(cta or {})) do
            if rawget(k, "__layer") == "BACKGROUND" then ctaBg = k end
        end
        local pa = ns.Skin.T.panelAlt
        check("[7] the CTA stands on the same panelAlt ground as the ghost",
            ctaBg ~= nil and rawget(ctaBg, "__vc") ~= nil
            and rawget(ctaBg, "__vc")[1] == pa[1] and rawget(ctaBg, "__vc")[2] == pa[2]
            and rawget(ctaBg, "__vc")[3] == pa[3],
            ctaBg and table.concat(rawget(ctaBg, "__vc"), ", ") or "no ground")

        -- The ink: the band's one live ink (ghostInk), not the accent's near-black.
        local ink = cta and rawget(cta.label, "__tc")
        check("[7] the CTA's text is the ghost's ink (white .70), not near-black on the accent",
            ink ~= nil and ink[1] == 1 and ink[2] == 1 and ink[3] == 1
            and math.abs(ink[4] - ACT.ghostInk) < 1e-3,
            ink and table.concat({ ink[1], ink[2], ink[3], ink[4] }, ", "))
        -- QM-061 re-pin: the CTA states its size in PHYSICAL pixels, so the
        -- string wears PhysPx(Skin.ACTION.size). QM-071: and no letterspacing --
        -- that was the last text difference between the two footer controls.
        -- This fixture has no C_CVar, so the live scale is 1 -- the size is 8.
        local ctaSize = ns.Skin.PhysPx(tonumber(ACT.size) or 8)
        check("[7] the CTA label wears the 8 physical px size with NO letterspacing",
            cta and cta.label.__font and math.abs(cta.label.__font[2] - ctaSize) < 1e-6
            and math.abs(rawget(cta.label, "__spacing") or 0) < 1e-6,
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
        -- QM-071: one shape -- the CTA is no taller than its neighbour.
        check("[7] the CTA and the ghost are the same 26 px (no taller CTA)",
            math.abs(rawget(cta, "__size")[2] - rawget(ghost, "__size")[2]) < 1e-6
            and math.abs(rawget(cta, "__size")[2] - 26) < 1e-6,
            rawget(cta, "__size")[2] .. " vs " .. rawget(ghost, "__size")[2])

        -- Hover .90, press .65, release back to .75 -- on the BORDER now.
        local edges = edgesOf(cta)
        local function edgeAlpha()
            return rawget(edges[1], "__vc")[4]
        end
        cta.__scripts.OnEnter(cta)
        check("[7] hover takes the border to .90", math.abs(edgeAlpha() - ACT.hover) < 1e-3, edgeAlpha())
        cta.__scripts.OnMouseDown(cta)
        check("[7] press takes the border to .65", math.abs(edgeAlpha() - ACT.press) < 1e-3, edgeAlpha())
        cta.__scripts.OnMouseUp(cta)
        cta.__scripts.OnLeave(cta)
        check("[7] leaving restores .75", math.abs(edgeAlpha() - ACT.fill) < 1e-3, edgeAlpha())
        -- ...and the ghost's border never moves.
        local gEdges = edgesOf(ghost)
        local gAlpha = gEdges[1] and rawget(gEdges[1], "__vc")[4]
        if type(ghost.__scripts.OnEnter) == "function" then ghost.__scripts.OnEnter(ghost) end
        ghost.__scripts.OnMouseDown(ghost)
        ghost.__scripts.OnMouseUp(ghost)
        if type(ghost.__scripts.OnLeave) == "function" then ghost.__scripts.OnLeave(ghost) end
        check("[7] the REFRESH border never moves (control .30 before and after)",
            gAlpha ~= nil and math.abs(rawget(gEdges[1], "__vc")[4] - gAlpha) < 1e-9,
            gAlpha and (gAlpha .. " -> " .. rawget(gEdges[1], "__vc")[4]) or "?")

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
        local v2 = cta2 and edgesOf(cta2)[1]
        local v2c = v2 and rawget(v2, "__vc")
        local ctrlEdge = ns.Skin.T.borderControl
        check("[7] ...its border drops the accent for the control border",
            v2c ~= nil and v2c[1] == ctrlEdge[1] and v2c[2] == ctrlEdge[2] and v2c[3] == ctrlEdge[3]
            and math.abs(v2c[4] - ctrlEdge[4]) < 1e-3,
            v2c and table.concat({ v2c[1], v2c[2], v2c[3], v2c[4] }, ", ") or "nil")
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
            has(text, "sections   : keep 2, mail:Brigid 2, mail:Coppergate 1, mail:Zephyrine 1, vendor 1 (rows drawn=7)"),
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
            has(t2, "sections   : keep 1, mail:Brigid 2, mail:Coppergate 1 (rows drawn=3)"), t2:match("sections   : ([^\n]*)"))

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
        local bag, nextId, prices = {}, 30000, {}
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
            function(id) prices[tostring(id)] = 100000 end)
        addItems(6, { name = "Old Rag", classID = 15, sub = 0, ilvl = 1, q = 0, sell = 40 })
        addItems(5, { name = "Odd Thing", classID = 15, sub = 0, ilvl = 1, q = 1, sell = 5, uncached = true })
        check("[10] fixture: 58 stacks", #bag == 58, #bag)

        reset()
        override("IsShiftKeyDown", function() return shift end)
        installBags({ [0] = bag })
        override("Auctionator", InstallAuctionator({ prices = prices }))
        local ns = loadFresh(files)
        for key, toon in pairs(ROLES) do ns.Alts:Set(key, toon) end
        -- QM-034: quest items are never drawn, and the fold/count cases here
        -- need all four sections present -- the 12 keep rows are bound trinkets.
        instrument()
        local okOpen, errOpen = pcall(ns.Main.Toggle, ns.Main)
        check("[10] 58 items: the window builds and draws", okOpen, errOpen)
        -- QM-088: 58 rows need every section open; the open state is 5 LOOK rows.
        OpenEverySection(ns)
        local info = ns.Main.LayoutInfo()
        check("[10] 4 sections: Keep, Mail to Coppergate, Vendor, Look (every reagent is an AH row, mailed to the bank alt)",
            sectionKeys(ns) == "keep=12 mail:Coppergate=35 vendor=6 look=5", sectionKeys(ns))
        -- 4 Fine Silk at 100000c each, minus the 5% cut = 95000c each; 6 rags at 40c each.
        -- QM-029 re-pin: those AH stacks are mailed to the bank alt now, so
        -- "mail 35 (Coppergate 35)" beside "AH 35" -- the same rows, two facts.
        -- QM-079: the 31 unpriced materials (13 Rich Ore + 18 Spare Cloth) are AH
        -- rows too, so the AH/FILL count moved from 4 to 35 and Look from 36 to 5
        -- (the 5 uncached Odd Thing). The coin total is unchanged: unpriced rows
        -- add no copper.
        check("[10] the summary is the card's line, with the total",
            info.summary == "58 items " .. DOT .. " keep 12 " .. DOT .. " mail 35 (Coppergate 35) " .. DOT
            .. " AH 35 " .. DOT .. " vendor 6 " .. DOT .. " look 5 " .. DOT .. " ~38g 2s", info.summary)
        check("[10] the AH piles ride the Fill: the button states the count, the note the toon",
            info.mailButton == "FILL " .. DOT .. " 35"
            and info.footNote == "to Coppergate " .. DOT .. " 35 items",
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
        -- QM-079: the 13 ore rows are AH rows now (unpriced reagents), so the
        -- filter's own count is unchanged and only its section label moved.
        check("[10] 'ore' leaves only the 13 ore rows (Spare Cloth, Fine Silk... do not match)",
            #shownRows() == 13 and sectionKeys(ns) == "mail:Coppergate=13", #shownRows() .. " " .. sectionKeys(ns))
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
        -- QM-093: AH's next chip is DISENCHANT now; no enchanter in this world,
        -- so the row is disenchanted here and leaves the bank alt's mail pile
        -- (35 -> 34) for a Disenchant header of its own.
        check("[10] AH -> DE moves that one item and nothing else",
            sectionKeys(ns) == "keep=12 mail:Coppergate=34 disenchant=1 vendor=6 look=5"
            and ns.db.overrides[itemId].verdict == "disenchant", sectionKeys(ns))
    end

    -- ================================= 11 QM-088 open state + mailbox binding
    do
        -- (1) A bag where every verdict has rows -- LOOK included (an uncached
        -- item with a price: the same shape section 10's five look rows have) --
        -- so "only LOOK's rows" is a claim with rows behind it. Opened with
        -- keepFolds: the OPEN state, untouched. Sections: keep, mail:Brigid,
        -- mail:Coppergate (the uncached-priced Misc thing goes to the bank alt,
        -- and so does the priced Linen -- QM-091 means there is NO auction
        -- header here), mail:Zephyrine, vendor, look.
        ITEMS[10001] = { name = "Odd Thing", classID = 15, sub = 0, ilvl = 1, q = 1, sell = 5, uncached = true }
        local NINE = { [0] = { 1234, 3322, 2318, 2770, 2771, 2589, 2589, 7001, 9999, 10001 } }
        local ns = openWindow(files, NINE, ROLES, true, true)
        local win = _G.FacteurFrame
        local info = ns.Main.LayoutInfo()
        local wrong, lookRows, keys = {}, 0, {}
        for _, s in ipairs(info.sections or {}) do
            keys[#keys + 1] = s.key .. (s.collapsed and "(folded)" or "(open)")
            local want = (s.key ~= "look")
            if (s.collapsed and true or false) ~= want then wrong[#wrong + 1] = s.key end
            if s.key == "look" then lookRows = s.count end
        end
        check("[11] on open: every header folded except LOOK",
            #wrong == 0 and #info.sections == 6 and lookRows > 0, table.concat(keys, " "))
        check("[11] ...and the render draws only LOOK's rows",
            lookRows > 0 and #shownRows() == lookRows,
            #shownRows() .. " drawn / look=" .. lookRows .. " :: " .. table.concat(keys, " "))
        check("[11] ...with the chevrons in their poses (folded headers right, LOOK open)",
            type(headerFor("keep").caret) == "table" and headerFor("keep").caret.open == false
            and headerFor("look") ~= nil and headerFor("look").caret.open == true,
            tostring(headerFor("keep").caret and headerFor("keep").caret.open)
            .. "/" .. tostring(headerFor("look").caret and headerFor("look").caret.open))

        -- (2) a manual toggle works during the session, and the NEXT open is the
        -- default again: the reset lives on SHOW, not on build.
        local keep = headerFor("keep")
        keep.__scripts.OnClick(keep)
        check("[11] a manual toggle still opens KEEP mid-session", #shownRows() == lookRows + 2, #shownRows())
        ns.Main:Toggle()          -- hide
        ns.Main:Toggle()          -- show -> the default comes back
        local folded = {}
        for _, s in ipairs((ns.Main.LayoutInfo() or {}).sections or {}) do folded[s.key] = s.collapsed end
        check("[11] the next open is folded again (reset on SHOW, not on build)",
            folded.keep == true and not folded.look and #shownRows() == lookRows, sectionKeys(ns))

        -- (3) a SIXTH key the model can produce -- MUTED, from muting a verdict --
        -- is folded by the same rule; a hardcoded five-key list would leave it open.
        local chips = ns.Main.filterChips
        chips.vendor.__scripts.OnClick(chips.vendor, "LeftButton")
        ns.Main:Toggle()
        ns.Main:Toggle()
        local mutedSeen, mutedFolded, lookStillOpen = false, false, false
        for _, s in ipairs((ns.Main.LayoutInfo() or {}).sections or {}) do
            if s.key == "muted" then mutedSeen, mutedFolded = true, s.collapsed == true end
            if s.key == "look" then lookStillOpen = not s.collapsed end
        end
        check("[11] a sixth section is folded by the same rule, not by a key list",
            mutedSeen and mutedFolded and lookStillOpen, sectionKeys(ns))
        chips.vendor.__scripts.OnClick(chips.vendor, "LeftButton")   -- un-mute

        -- (4) the reported bug: the PLAYER opened the window at a mailbox and
        -- walked away. MAIL_CLOSED must take it down, mailAutoOpened or not.
        _G.MailFrame = CreateFrame("Frame", "MailFrame")
        ns.Main:Toggle()          -- close
        _G.MailFrame:Show()
        ns.Main:Toggle()          -- the PLAYER opens it, with MailFrame up
        local fired = fireEvent("MAIL_SHOW")
        check("[11] MAIL_SHOW reaches the addon's event frame", fired > 0, fired)
        check("[11] the player's window is up at the mailbox", win:IsShown() == true)
        _G.MailFrame:Hide()
        fireEvent("MAIL_CLOSED")
        check("[11] MAIL_CLOSED closes a window the PLAYER opened (the reported bug)",
            win:IsShown() == false)

        -- (5) a window opened in the FIELD was never bound: neither MAIL_CLOSED
        -- nor walking around the world is its business.
        ns.Main:Toggle()          -- shown, MailFrame hidden
        check("[11] a window opened in the field is up", win:IsShown() == true)
        fireEvent("MAIL_CLOSED")
        check("[11] ...and MAIL_CLOSED leaves it alone (never bound)", win:IsShown() == true)
        fireEvent("PLAYER_STARTED_MOVING")
        check("[11] ...and so does movement in the world", win:IsShown() == true)
        ns.Main:Toggle()          -- close it again

        -- (6) the range-exit backstop: a bound window whose mailbox went away
        -- WITHOUT a MAIL_CLOSED (the client that just closes the frame).
        _G.MailFrame:Show()
        ns.Main:Toggle()          -- the player opens it at the mailbox -> bound
        _G.MailFrame:Hide()
        fireEvent("PLAYER_STARTED_MOVING")
        check("[11] moving out of range closes a bound window (no MAIL_CLOSED needed)",
            win:IsShown() == false)

        -- (7) ...but a moving player whose mailbox is still open keeps it.
        _G.MailFrame:Show()
        ns.Main:Toggle()
        fireEvent("PLAYER_STARTED_MOVING")
        check("[11] movement with the mailbox still open keeps the window", win:IsShown() == true)

        -- (8) combat: hiding steals no screen, so a bound window still closes;
        -- MAIL_SHOW opening it in combat is still refused (QM-010, unchanged).
        _G.MailFrame:Hide()
        override("InCombatLockdown", function() return true end)
        fireEvent("MAIL_CLOSED")
        check("[11] a bound window still closes in combat (hiding takes no screen)",
            win:IsShown() == false)
        fireEvent("MAIL_SHOW")
        check("[11] ...and MAIL_SHOW in combat still does not open it", win:IsShown() == false)
        _G.InCombatLockdown = nil
    end

    -- ======== 17 QM-095: a highlighted row keeps its own text, inside its rect
    -- The player's screenshot (v0.27.3, "potion", uiScale 0.64): the hover wash
    -- painted OVER the text (a HIGHLIGHT texture), the reason ran past its
    -- column, the hint line hung out of the bottom of the row. Every rect below
    -- is read off the anchors AS WRITTEN (SetPoint(own, relTo, their, x, y): p[1]
    -- is the point on THIS frame, p[3] the point on the relative one), never
    -- hard-coded; the one pinned number is LABEL_W.
    do
        local LONGNAME = { [0] = { 2770, 2589, 2589, 765, 9501 } }
        local EPS = 1e-6
        local function near(a, b) return a ~= nil and b ~= nil and math.abs(a - b) < EPS end
        local function plain(s)
            local t = tostring(s or "")
            t = t:gsub("|c%x%x%x%x%x%x%x%x", "")
            t = t:gsub("|r", "")
            return t
        end
        --- How wide `fs` draws its VISIBLE text (colour escapes are not ink).
        local function measure(fs)
            local old = fs:GetText()
            fs:SetText(plain(old))
            local w = fs:GetStringWidth()
            fs:SetText(old)
            return w
        end
        local function fmt(r)
            if not r then return "nil" end
            return ("x %.2f..%.2f y %.2f..%.2f"):format(r.l, r.r, r.b, r.t)
        end

        local CONTENT = { l = 0, r = 592, t = 0, b = -100000 }
        local function anchorPoint(rect, anchor, x, y)
            local a = tostring(anchor)
            local px, py
            if a:find("LEFT") then px = rect.l + (x or 0)
            elseif a:find("RIGHT") then px = rect.r + (x or 0)
            else px = (rect.l + rect.r) / 2 + (x or 0) end
            if a:find("TOP") then py = rect.t + (y or 0)
            elseif a:find("BOTTOM") then py = rect.b + (y or 0)
            else py = (rect.t + rect.b) / 2 + (y or 0) end
            return px, py
        end
        local function sizeOf(w)
            local sz = rawget(w, "__size")
            return rawget(w, "__w") or (sz and sz[1]), rawget(w, "__h") or (sz and sz[2])
        end
        local rectOf
        rectOf = function(w, depth)
            depth = (depth or 0) + 1
            if depth > 8 or type(w) ~= "table" then return nil end
            local all = rawget(w, "__all")
            if type(all) == "table" then return rectOf(all, depth) end
            local pts = rawget(w, "__pts") or {}
            if #pts == 0 then return nil end
            local l, r, t, b, cx, cy
            for _, p in ipairs(pts) do
                local rel = p[2] or rawget(w, "__parent")
                local rect = (rel == _G.FacteurScrollContent) and CONTENT
                    or (type(rel) == "table" and rectOf(rel, depth) or nil)
                if rect then
                    local own = tostring(p[1] or "CENTER")
                    local their = tostring(p[3] or own)
                    local px, py = anchorPoint(rect, their, p[4], p[5])
                    if own:find("LEFT") then l = px
                    elseif own:find("RIGHT") then r = px
                    else cx = px end
                    if own:find("TOP") then t = py
                    elseif own:find("BOTTOM") then b = py
                    else cy = py end
                end
            end
            local ww, hh = sizeOf(w)
            if hh == nil and rawget(w, "__kind") == "FontString" then
                local f = rawget(w, "__font")
                hh = math.ceil(tonumber(type(f) == "table" and f[2]) or 10)
            end
            if ww == nil then
                if l ~= nil and r ~= nil then ww = r - l
                elseif cx ~= nil then ww = 0 end
            end
            if l == nil then l = (r ~= nil and ww ~= nil) and (r - ww) or ((cx or 0) - (ww or 0) / 2) end
            if r == nil then r = (l or 0) + (ww or 0) end
            if t == nil then
                if b ~= nil and hh ~= nil then t = b + hh
                else t = (cy or 0) + (hh or 0) / 2 end
            end
            if b == nil then b = t - (hh or 0) end
            return { l = l, r = r, t = t, b = b }
        end

        -- 592 - 33 (icon left 9 + 16 + 8) - 8 - 200 (reason) - 8 - 44 (chip) - 10
        local LABEL_W, REASON_W = 289, 200
        local SCALES = { { 0.5, "0.5" }, { 0.64, "0.64" }, { 0.75, "0.75" }, { 1.0, "1.0" } }
        local drift, longText, lastNs = {}, {}, nil

        for _, sc in ipairs(SCALES) do
            local tag = sc[2]
            scaleCvar = tag
            local ns = openWindow(files, LONGNAME, ROLES, false)
            -- QM-199: the row hint was the everyone-floor sentence; that model is
            -- retired, so no floor is set here and no hint may appear.
            ns.Main.Refresh()
            _G.OpenEverySection(ns)
            lastNs = ns
            local rowH = ns.Main.RowBox()
            local rows = shownRows()

            -- names, reasons, hints: measured against the box the anchors draw
            local nameBad, reasonBad, hintBad, hintN, floorHint = {}, {}, {}, 0, 0
            local labelBox, reasonBox
            for _, row in ipairs(rows) do
                local rowR, lr, rr = rectOf(row), rectOf(row.label), rectOf(row.reason)
                local lbox = lr and (lr.r - lr.l) or nil
                local rbox = rr and (rr.r - rr.l) or nil
                labelBox = labelBox or lbox
                reasonBox = reasonBox or rbox
                local name, reason = text(row.label), text(row.reason)
                local lw, rw = measure(row.label), measure(row.reason)
                -- A cut string must FIT: ending in "..." explains a cut, it does not
                -- excuse an overflow (Truncate's own "..." is a character cap, not a fit).
                if not (lbox and lw <= lbox + EPS) then
                    nameBad[#nameBad + 1] = ("%q w=%.1f box=%s"):format(plain(name), lw, tostring(lbox))
                end
                if not (rbox and rw <= rbox + EPS) then
                    reasonBad[#reasonBad + 1] = ("%q w=%.1f box=%s"):format(plain(reason), rw, tostring(rbox))
                end
                if rawget(row.hint, "__shown") and plain(text(row.hint)) ~= "" then
                    hintN = hintN + 1
                    local hp = plain(text(row.hint))
                    if hp:find("everyone", 1, true) or hp:find("needs", 1, true) then
                        floorHint = floorHint + 1
                    end
                    local hr = rectOf(row.hint)
                    if not (hr and rowR and hr.t <= rowR.t + EPS and hr.b >= rowR.b - EPS) then
                        hintBad[#hintBad + 1] = ("%q hint %s row %s"):format(hp, fmt(hr), fmt(rowR))
                    end
                end
            end
            drift[#drift + 1] = ("%s:label=%s,reason=%s"):format(tag, tostring(labelBox), tostring(reasonBox))
            drift[tag] = { label = labelBox, reason = reasonBox }
            local long = rowFor("Everburning")
            longText[tag] = long and plain(text(long.label)) or ""

            check(("[17] at %s every item name fits its box or ends in ..."):format(tag),
                #rows > 0 and #nameBad == 0,
                #rows .. " rows, rowH " .. tostring(rowH) .. " :: " .. table.concat(nameBad, " | "))
            check(("[17] at %s every reason fits its column or ends in ..."):format(tag),
                #rows > 0 and #reasonBad == 0,
                #rows .. " rows :: " .. table.concat(reasonBad, " | "))
            check(("[17] at %s every hint stays inside its row and names no retired floor"):format(tag),
                #hintBad == 0 and floorHint == 0,
                hintN .. " hints, rowH " .. tostring(rowH) .. ", floor hints " .. tostring(floorHint)
                    .. " :: " .. table.concat(hintBad, " | "))

            -- the reason, the chip and the icon (with its quality border) sit on the
            -- NAME line's centre (the label is the top of the centred two-line
            -- block, not the row's middle)
            local lineBad = {}
            for _, row in ipairs(rows) do
                local function mid(rc) return rc and (rc.t + rc.b) / 2 or nil end
                local lc, rc, cc = mid(rectOf(row.label)), mid(rectOf(row.reason)), mid(rectOf(row.chip))
                local ic, bc = mid(rectOf(row.icon)), mid(rectOf(rawget(row, "iconBorder")))
                local function on(c) return c and lc and math.abs(c - lc) <= 1 end
                if not (lc and on(rc) and on(cc) and on(ic) and on(bc)) then
                    lineBad[#lineBad + 1] = ("%q label %s reason %s chip %s icon %s border %s"):format(
                        plain(text(row.label)), tostring(lc), tostring(rc), tostring(cc),
                        tostring(ic), tostring(bc))
                end
            end
            check(("[17] at %s the reason, the chip and the icon ride the name line"):format(tag),
                #rows > 0 and #lineBad == 0,
                #rows .. " rows, rowH " .. tostring(rowH) .. " :: " .. table.concat(lineBad, " | "))

            -- selection: through the row's own scripts, the way the client drives it
            local ore = rowFor("Copper Ore")
            local geo = {}
            if ore then
                ore.__scripts.OnMouseDown(ore, "LeftButton")
                ore.__scripts.OnMouseUp(ore, "LeftButton")
                ore = rowFor("Copper Ore") or ore
                local row = rectOf(ore)
                local bg = rectOf(rawget(ore, "selBg"))
                local e = {}
                for i, edge in ipairs(rawget(ore, "selBorder") or {}) do e[i] = rectOf(edge) end
                local top, bot, lef, rig = e[1], e[2], e[3], e[4]
                local function inside(x) return x and row and x.l >= row.l - EPS and x.r <= row.r + EPS
                    and x.t <= row.t + EPS and x.b >= row.b - EPS end
                local ok = row ~= nil and bg ~= nil and top ~= nil and bot ~= nil and lef ~= nil and rig ~= nil
                if ok then
                    ok = near(bg.l, row.l) and near(bg.r, row.r) and near(bg.t, row.t) and near(bg.b, row.b)
                        and inside(top) and inside(bot) and inside(lef) and inside(rig)
                        and near(lef.l, row.l) and near(rig.r, row.r)
                        and near(top.t, row.t) and near(bot.b, row.b)
                        and near(lef.r - lef.l, rig.r - rig.l)
                        and near(top.t - top.b, bot.t - bot.b)
                end
                geo = { ok = ok, detail = ("row %s | selBg %s | top %s | bottom %s | left %s | right %s | shown %s")
                    :format(fmt(row), fmt(bg), fmt(top), fmt(bot), fmt(lef), fmt(rig),
                        tostring(ore.selBg and ore.selBg:IsShown())) }
            end
            check(("[17] at %s the selection wash and its 4 edges cover exactly the row"):format(tag),
                geo.ok == true, geo.detail or "no Copper Ore row")

            -- nothing on HIGHLIGHT may paint over a row or a chip
            local over = {}
            for _, row in ipairs(rows) do
                for _, owner in ipairs({ row, row.chip }) do
                    for _, k in ipairs(kids(owner)) do
                        if rawget(k, "__kind") == "Texture" and rawget(k, "__layer") == "HIGHLIGHT" then
                            over[#over + 1] = plain(text(row.label)) .. (owner == row and "/row" or "/chip")
                        end
                    end
                end
            end
            check(("[17] at %s no texture on HIGHLIGHT covers a row or a chip"):format(tag),
                #rows > 0 and #over == 0, #rows .. " rows :: " .. table.concat(over, ", "))
        end
        scaleCvar = nil

        -- the label's box is the box its anchors draw: ONE number, 289
        local driftBad = {}
        for _, sc in ipairs(SCALES) do
            local d = drift[sc[2]]
            if not (d and near(d.label, LABEL_W) and near(d.reason, REASON_W)) then
                driftBad[#driftBad + 1] = sc[2] .. ":" .. tostring(d and d.label) .. "/" .. tostring(d and d.reason)
            end
        end
        check("[17] the label's fit box is the box its anchors draw",
            #driftBad == 0, table.concat(drift, " ") .. " want " .. LABEL_W .. "/" .. REASON_W)

        local at5, at1 = longText["0.5"] or "", longText["1.0"] or ""
        check("[17] the 40-char name is ellipsized at 0.5 and whole at 1.0",
            at5:sub(-3) == "..." and at1:sub(-3) ~= "..." and at1:find("Everburning", 1, true) ~= nil,
            ("0.5 %q | 1.0 %q"):format(at5, at1))

        -- a folded section draws its header and no rows
        local info = lastNs.Main.LayoutInfo() or {}
        local pick
        for _, s in ipairs(info.sections or {}) do
            if not pick and s.count > 0 and not s.collapsed then pick = s end
        end
        local before = #shownRows()
        local head = pick and headerFor(pick.key)
        if head then head.__scripts.OnClick(head) end
        local after = #shownRows()
        local head2 = pick and headerFor(pick.key)
        check("[17] a folded section draws its header and no rows",
            pick ~= nil and head2 ~= nil and after == before - pick.count,
            ("%s: rows %d -> %d (section had %d), header shown %s"):format(
                tostring(pick and pick.key), before, after, pick and pick.count or -1, tostring(head2 ~= nil)))
    end

    -- ==================================== 18 QM-197: the window is resizable
    -- Drives the PLAYER path, not a module: the grip's own OnDragStart/OnDragStop
    -- and the client's OnSizeChanged. The grip's drag is the engine's own
    -- StartSizing; the suite simulates the engine's step by setting a size, which
    -- is exactly what the client then reports through OnSizeChanged.
    do
        local EPS = 1e-6
        local function near(a, b) return a ~= nil and b ~= nil and math.abs(a - b) < EPS end
        -- the client runs its C_Timer callbacks; the stub queues them, so the
        -- suite drains the queue exactly as the frame would
        local function settle()
            if type(_G.RUN_TIMERS) == "function" then _G.RUN_TIMERS(50) end
        end
        -- QM-232: this block pins the QM-197 path in the mode it still exists --
        -- the kill switch re-enabled. The shipped default (no grip, no bounds,
        -- 620x560) is qm232.lua's [1]/[2].
        local ns = openWindow(files, EIGHT, ROLES, false, nil, true)
        local win = _G.FacteurFrame
        local grip = _G.FacteurResizeGrip
        check("[18] the window is resizable and states its floor", win and win:IsResizable() == true
            and (rawget(win, "__resizeBounds") or {})[1] == 620
            and (rawget(win, "__resizeBounds") or {})[2] == 560,
            win and ("resizable=%s bounds=%s"):format(tostring(win:IsResizable()),
                table.concat(rawget(win, "__resizeBounds") or {}, "x")))
        check("[18] the grip is a real control in the window's bottom-right corner", grip ~= nil
            and rawget(grip, "__parent") == win
            and (rawget(grip, "__pts") or {})[1]
            and (rawget(grip, "__pts") or {})[1][1] == "BOTTOMRIGHT"
            and (rawget(grip, "__pts") or {})[1][2] == win,
            grip and tostring((rawget(grip, "__pts") or {})[1] and (rawget(grip, "__pts") or {})[1][1]))
        check("[18] the grip is drawn in PHYSICAL pixels (16) at this scale", grip ~= nil
            and near((rawget(grip, "__size") or {})[1] or 0, 16 / ns.Main.Scale()),
            grip and tostring((rawget(grip, "__size") or {})[1]))

        -- the drag: StartSizing("BOTTOMRIGHT") on the engine, StopMovingOrSizing on release
        if grip then
            grip.__scripts.OnDragStart(grip)
            check("[18] a grip drag starts SIZING the window from its bottom-right corner",
                type(rawget(win, "__sizing")) == "table" and rawget(win, "__sizing").point == "BOTTOMRIGHT",
                tostring(type(rawget(win, "__sizing"))))
            -- the engine's step: the window is now bigger, and it says so (OnSizeChanged)
            win:SetSize(820, 700, win)
            settle()
            local ri = ns.Main.resizeInfo
            check("[18] a larger size is accepted (no clamp) and the layout follows",
                near(ri.w, 820) and near(ri.h, 700) and ri.clamped == nil,
                ("w=%s h=%s clamped=%s"):format(tostring(ri.w), tostring(ri.h), tostring(ri.clamped)))
            -- every derived width, from the ONE table the draw reads
            local content = _G.FacteurScrollContent
            check("[18] the scroll content is the window less its 28px gutter (820 - 28)",
                near(tonumber(content and content:GetWidth()) or 0, 820 - 28),
                tostring(content and content:GetWidth()))
            local row = rowFor("Tattered Rag")
            check("[18] a row is as wide as the content area (820 - 28)",
                row ~= nil and near(tonumber(row:GetWidth()) or 0, 792),
                tostring(row and row:GetWidth()))
            check("[18] ...and the name column grew with it (792 - 33 - 8 - 200 - 8 - 44 - 10)",
                row ~= nil and near((rawget(row.label, "__w") or 0), 489),
                row and tostring(rawget(row.label, "__w")))
            check("[18] the reason column keeps its own 200 (a wider window grows the CONTENT, not the gaps)",
                row ~= nil and near((rawget(row.reason, "__w") or 0), 200),
                row and tostring(rawget(row.reason, "__w")))
            -- a taller window shows more rows: the scroll viewport is anchored to
            -- the frame's bottom, so its height grows by exactly the delta
            local pts = rawget(_G.FacteurScrollFrame, "__pts") or {}
            local topPt, bottomPt = pts[1], pts[2]
            check("[18] a taller window grows the scroll viewport (its bottom is the window's bottom)",
                topPt and bottomPt and topPt[1] == "TOPLEFT" and bottomPt[1] == "BOTTOMRIGHT",
                tostring(topPt and topPt[1]) .. "/" .. tostring(bottomPt and bottomPt[1]))
            -- the grip's release: the engine stops and the last size is applied
            grip.__scripts.OnDragStop(grip)
            check("[18] releasing the grip stops the sizing", rawget(win, "__sizingStopped") == true)

            -- a PAGE follows the frame: the STOCK tab re-derives its column table
            -- from the PAGE's own live width (the page is the window less its
            -- 2 px outline, so 618 - 24 at the default and 818 - 24 after the
            -- resize) -- the hook Tabs.Resize calls, not a module function the
            -- player never runs. The default side is MEASURED at 620, never the
            -- value left over from the 820 above.
            local stock = ns.StockUI
            local function stockTableW()
                return stock and type(stock.TableWidth) == "function" and stock.TableWidth() or nil
            end
            ns.Tabs.Select("stock")
            win:SetSize(620, 560, win)
            settle()
            local w620 = stockTableW()
            win:SetSize(820, 700, win)
            settle()
            local w820 = stockTableW()
            check("[18] a page re-derives its ONE column table on a resize ((620-2)-24 -> (820-2)-24)",
                near(w620, 594) and near(w820, 794),
                tostring(w620) .. " -> " .. tostring(w820))

            -- no zig-zag tiers: at 620, 700 and 900 the ONE column table is inset
            -- by the same PAD on both edges (left inset == right inset), the
            -- columns never overlap, and the right column ends exactly on the
            -- table's right edge. Every number is compared against the PAGE's
            -- live width, never against the table's own answer twice, so a
            -- hardcoded TABLE_W fails here as well.
            local tiers, tierBad = {}, {}
            if stock and type(stock.Columns) == "function" and type(stock.Insets) == "function" then
                for _, winW in ipairs({ 620, 700, 900 }) do
                    win:SetSize(winW, 620, win)
                    settle()
                    local pad, tableW, pageW = stock.Insets()
                    local cols = stock.Columns()
                    local overlap
                    for i = 2, #cols do
                        local prev = cols[i - 1]
                        if prev.x + prev.w > cols[i].x + 0.001 then
                            overlap = prev.key .. "/" .. cols[i].key
                        end
                    end
                    local last = cols[#cols]
                    local ok = near(pageW - tableW, 2 * pad) and overlap == nil
                        and near(last.x + last.w, tableW)
                    tiers[#tiers + 1] = ("%d: table=%s page=%s inset=%s%s%s"):format(
                        winW, tostring(tableW), tostring(pageW),
                        tostring(near(pageW - tableW, 2 * pad)),
                        overlap and (" overlap=" .. overlap) or "",
                        near(last.x + last.w, tableW) and "" or " right!=table")
                    if not ok then tierBad[#tierBad + 1] = winW end
                end
            else
                tierBad[#tierBad + 1] = "no Columns()/Insets() reader"
            end
            check("[18] the column table keeps ONE set of tiers at 620 / 700 / 900 (no zig-zag)",
                #tierBad == 0, table.concat(tiers, " | ") .. " bad=" .. tostring(tierBad[1]))

            -- the same at 0.64 happens at the END of this block: Skin caches the
            -- scale per LOAD, so the only honest 0.64 run re-opens the window
            -- (the pattern this suite's own scale blocks use).
            ns.Tabs.Select("items")
            win:SetSize(620, 560, win)
            settle()
        end

        -- the SETTINGS page follows a taller window too: it takes Tabs' live
        -- size, and the gold column's bottom row (the Orders switch) is re-placed
        -- off the footer instead of staying at the default 396.
        win:SetSize(820, 700, win)
        settle()
        ns.Tabs.Select("settings")
        settle()
        local settingsPage = _G.FacteurSettings
        local sw = _G.FacteurOrdersToggle
        local pageH = settingsPage and tonumber(settingsPage:GetHeight())
        local swPt = sw and (rawget(sw, "__pts") or {})
        local swLast = swPt and swPt[#swPt]
        local swY = swLast and swLast[#swLast]     -- the y is the last argument of the LAST SetPoint
        check("[18] the SETTINGS page follows a taller window (its bottom row rides the footer)",
            pageH ~= nil and near(pageH, 700 - 38 - 24 - 1)
            and swY ~= nil and near(swY, -((pageH or 0) - 64 - 37)),
            ("pageH=%s switchY=%s"):format(tostring(pageH), tostring(swY)))
        ns.Tabs.Select("items")
        win:SetSize(620, 560, win)
        settle()

        -- the floor: a drag below the minimum is clamped, with a named reason
        win:SetSize(400, 300, win)
        settle()
        local ri2 = ns.Main.resizeInfo
        local sz = rawget(win, "__size") or {}
        check("[18] dragging below the floor clamps to exactly 620x560",
            near(sz[1], 620) and near(sz[2], 560), tostring(sz[1]) .. "x" .. tostring(sz[2]))
        check("[18] ...and the clamp states its reason (never a silent no-op)",
            ri2.clamped == "min 620x560" and near(ri2.w, 620) and near(ri2.h, 560), tostring(ri2.clamped))
        local rowBack = rowFor("Tattered Rag")
            check("[18] ...and every width came back to the default (content 592, row 592, label 289)",
                near(tonumber(_G.FacteurScrollContent and _G.FacteurScrollContent:GetWidth()) or 0, 592)
                and rowBack ~= nil and near(tonumber(rowBack:GetWidth()) or 0, 592)
                and near(rawget(rowBack.label, "__w") or 0, 289),
                tostring(_G.FacteurScrollContent and _G.FacteurScrollContent:GetWidth()) .. " :: "
                .. tostring(rowBack and rawget(rowBack.label, "__w")))

        -- the ceiling: what fits the screen in UI units, from UIParent's own rect
        check("[18] the ceiling is the screen, not a literal (UIParent 1280x720 less 8 each side)",
            near(ri2.maxW, 1280 - 16) and near(ri2.maxH, 720 - 16),
            ("max=%sx%s"):format(tostring(ri2.maxW), tostring(ri2.maxH)))
        local oldW, oldH = _G.UIParent.__w, _G.UIParent.__h
        _G.UIParent:SetSize(900, 600, _G.UIParent)
        win:SetSize(900, 600, win)
        settle()
        local ri3 = ns.Main.resizeInfo
        check("[18] a smaller screen re-derives the ceiling (900x600 less 8 each side)",
            near(ri3.maxW, 900 - 16) and near(ri3.maxH, 600 - 16),
            ("max=%sx%s"):format(tostring(ri3.maxW), tostring(ri3.maxH)))
        _G.UIParent:SetSize(oldW, oldH, _G.UIParent)
        win:SetSize(620, 560, win)
        settle()

        -- UI_SCALE_CHANGED re-derives (the event, never a poll)
        local events = _G.FacteurDisplayEvents
        check("[18] the window owns a UI_SCALE_CHANGED handler frame", events ~= nil
            and type(events.__scripts.OnEvent) == "function")
        check("[18] the window SUBSCRIBES to UI_SCALE_CHANGED (an event, never an OnUpdate poll)",
            events ~= nil and (rawget(events, "__events") or {}).UI_SCALE_CHANGED == true
            and rawget(events, "__scripts").OnUpdate == nil
            and rawget(win, "__scripts").OnUpdate == nil,
            ("registered=%s eventsOnUpdate=%s windowOnUpdate=%s"):format(
                tostring(events and (rawget(events, "__events") or {}).UI_SCALE_CHANGED),
                tostring(events and rawget(events, "__scripts").OnUpdate ~= nil),
                tostring(rawget(win, "__scripts").OnUpdate ~= nil)))
        if events and events.__scripts.OnEvent then
            local beforeLayouts = ns.Main.resizeInfo.layouts
            scaleCvar = "0.64"
            pcall(events.__scripts.OnEvent, events, "UI_SCALE_CHANGED")
            scaleCvar = nil
            check("[18] UI_SCALE_CHANGED re-runs the layout (a scale change is a layout change)",
                ns.Main.resizeInfo.layouts > beforeLayouts,
                tostring(beforeLayouts) .. " -> " .. tostring(ns.Main.resizeInfo.layouts))
        end

        -- the grip must never take the MOVE drag: the window's own drag is untouched
        check("[18] the grip is a separate frame from the window (it cannot steal the MOVE drag)",
            ns.Main.grip ~= nil and ns.Main.grip ~= win
            and type(rawget(win, "__scripts").OnDragStart) == "function")
        win.__scripts.OnDragStart(win)
        check("[18] ...and the window body's drag calls StartMoving (never StartSizing)",
            rawget(win, "__moving") == true, tostring(rawget(win, "__moving")))
        win.__scripts.OnDragStop(win)

        -- /fac debug carries the answer
        local dump = ns.Debug.Build()
        check("[18] /fac debug states the size, the floor, the ceiling and the grip",
            has(dump, "window 620x560 min 620x560 max 1264x704")
            and has(dump, "resizable=yes bounds=yes grip=yes"),
            tostring(dump:match("resize     : [^\n]*")))

        -- the SAME layout at the player's 0.64: Skin caches the scale per LOAD,
        -- so the honest run re-opens the window at that scale (the pattern this
        -- suite's own scale blocks use) and resizes it there. The window's own
        -- numbers are UI units, so the table/inset pair must come back the same.
        scaleCvar = "0.64"
        local ns64 = openWindow(files, EIGHT, ROLES, false, nil, true)
        local win64 = _G.FacteurFrame
        local stock64 = ns64.StockUI
        win64:SetSize(820, 700, win64)
        settle()
        ns64.Tabs.Select("stock")
        settle()
        local pad64, table64, page64 = stock64.Insets()
        check("[18] at 0.64 a resize still leaves the table inset by PAD on both edges",
            near(page64 - table64, 2 * pad64) and near(table64, 794) and near(pad64, 12),
            ("table=%s page=%s pad=%s scale=%s"):format(tostring(table64),
                tostring(page64), tostring(pad64), tostring(ns64.Main.Scale())))
        check("[18] at 0.64 the grip is still 16 PHYSICAL pixels (25 UI units)",
            near((rawget(_G.FacteurResizeGrip, "__size") or {})[1] or 0, 16 / ns64.Main.Scale()),
            tostring((rawget(_G.FacteurResizeGrip, "__size") or {})[1]))
        scaleCvar = nil
    end

    out(("\n%d passed, %d failure(s)"):format(passes, failures))
    if failures > 0 then error("ux1 failures: " .. failures) end
end

_G.RUN = run
