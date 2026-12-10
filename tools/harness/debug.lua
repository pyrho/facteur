-- debug.lua -- QM-006 evidence: /fac debug. Run AFTER harness.lua (it uses that
-- strict widget/API stub):
--
--   node run.js <addonDir> harness.lua debug.lua
--
-- Four card checks, then the things the card's rules imply (read-only, never
-- throws, window + button + slash wiring). Every scenario loads the addon files
-- into a fresh namespace and puts the stub world back afterwards.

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

local function has(text, needle) return text:find(needle, 1, true) ~= nil end

-- ----------------------------------------------------------------- the world
local baseline = {}
for k in pairs(_G) do baseline[k] = true end
local originals = {}

--- Replace (or add) a global for one scenario; reset() puts it back.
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

local function serialize(v, seen)
    seen = seen or {}
    if type(v) ~= "table" then return type(v) .. ":" .. tostring(v) end
    if seen[v] then return "<cycle>" end
    seen[v] = true
    local keys = {}
    for k in pairs(v) do keys[#keys + 1] = k end
    table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)
    local parts = {}
    for _, k in ipairs(keys) do
        parts[#parts + 1] = tostring(k) .. "=" .. serialize(v[k], seen)
    end
    return "{" .. table.concat(parts, ",") .. "}"
end

--- A bag world: contents = { [bag] = { itemID, ... } }. Counts every read so a
--- test can prove the dump touched none of it. Slot "locked" flags follow the
--- mail attachments the way the client locks a stack that is on the mail.
local ITEMS = {
    [1234] = { name = "Quest MacGuffin", classID = 12, sub = 0, ilvl = 1, q = 1, sell = 0 },
    [2770] = { name = "Copper Ore", classID = 7, sub = 7, ilvl = 1, q = 1, sell = 1 },
}
local NAMES = { [99999] = "Mystery Thing" }   -- bag link carries a name GetItemInfo does not know yet

local function installBags(contents)
    local reads = { slots = 0, info = 0, link = 0, itemInfo = 0, instant = 0, pickup = 0 }
    local locked = {}
    local function link(id)
        local it = ITEMS[id]
        return ("|cff9d9d9d|Hitem:%d::::::::::|h[%s]|h|r"):format(id, it and it.name or NAMES[id] or "?")
    end
    override("C_Container", {
        GetContainerNumSlots = function(bag) reads.slots = reads.slots + 1; return #(contents[bag] or {}) end,
        GetContainerItemLink = function(bag, slot)
            reads.link = reads.link + 1
            local id = (contents[bag] or {})[slot]
            return id and link(id) or nil
        end,
        GetContainerItemInfo = function(bag, slot)
            reads.info = reads.info + 1
            local id = (contents[bag] or {})[slot]
            if not id then return nil end
            local it = ITEMS[id]
            return { itemID = id, stackCount = 1, quality = it and it.q or 1, isBound = false,
                hasNoValue = it and it.sell == 0 or false, questID = (it and it.classID == 12) and 1 or nil,
                isLocked = locked[bag .. ":" .. slot] == true }
        end,
        PickupContainerItem = function(bag, slot) reads.pickup = reads.pickup + 1; _G.__cursor = { bag, slot } end,
    })
    override("C_Item.GetItemInfo", function(id)
        reads.itemInfo = reads.itemInfo + 1
        local it = ITEMS[id]
        if not it then return nil end
        return it.name, link(id), it.q, it.ilvl, 1, "Trade Goods", "x", 20, "", "icon",
            it.sell, it.classID, it.sub, 0, 0, 0, false
    end)
    override("C_Item.GetItemInfoInstant", function(id)
        reads.instant = reads.instant + 1
        local it = ITEMS[id]
        if not it then return nil end
        return id, "x", "x", "", "icon", it.classID, it.sub
    end)
    return reads, locked
end

local SECTION_HEADERS = {
    -- QM-183: `equip` sits after roles, where Logic/Debug.lua registers it.
    "client     :", "player     :", "zone       :", "roles      :", "equip      :", "keep       :",
    "minimums   :", "stock      :", "scan       :", "verdicts   :", "de         :", "wear       :", "upgrade    :", "sections   :", "header     :", "orders     :", "prices     :", "mail       :",
    "vendor     :", "ahpanel    :", "money      :", "gold       :", "market     :", "posts      :", "posting    :", "buy        :", "itemindex  :", "tooltip    :",
    "frames     :", "drag       :", "overrides  :", "errors     :",
}

--- Every header present, in the card's order, between the opening and closing line.
local function inOrder(text)
    local pos = text:find("=== Facteur ", 1, true)
    if not pos then return false, "no opening line" end
    for _, h in ipairs(SECTION_HEADERS) do
        local at = text:find("\n" .. h, pos, true)
        if not at then return false, "missing or out of order: " .. h end
        pos = at
    end
    local last = text:find("\n=== end ===", pos, true)
    if not last then return false, "no closing line" end
    return true
end

local function hasWord(text, word)
    return text:find("%f[%w]" .. word .. "%f[%W]") ~= nil
end

-- -------------------------------------------------------------------- RUN
local function run(files)
    local clock = 1000
    local inCombat = false

    -- ================================================================== 1
    -- Nothing configured: no roles, no bags, no mailbox, cold prices, no scan.
    reset()
    override("C_Container", {
        GetContainerNumSlots = function() return 0 end,
        GetContainerItemLink = function() return nil end,
        GetContainerItemInfo = function() return nil end,
    })
    override("GetTime", function() return clock end)
    override("GetZoneText", function() return "Stormwind City" end)
    override("GetRealmName", function() return "Forever-Test" end)
    override("InCombatLockdown", function() return inCombat end)
    override("C_AddOns", { GetAddOnMetadata = function(addon, field)
        -- what the client reads out of the .toc: the same version the code carries
        if addon == "Facteur" and field == "Version" then return _G.__tocVersion end
    end })
    do
        local ns = loadFresh(files)
        _G.__tocVersion = ns.version
        check("[1] Debug module is wired as ns.Debug",
            type(ns.Debug) == "table" and type(ns.Debug.Build) == "function")
        local ok, text = pcall(ns.Debug.Build)
        check("[1] nothing configured: dump builds without error", ok and type(text) == "string", text)
        text = ok and text or ""
        local ordered, why = inOrder(text)
        check("[1] every section header, in the card's order", ordered, why)
        -- QM-175: the own-auction log is RETIRED. Its section survives as ONE
        -- line pointing at the addon that owns the record now (Midas's ledger
        -- and /midas trades), and none of the log's old counters moved in.
        local postsDump = text:match("\nposts      : ([^\n]*)")
        check("[1] the posts section is ONE line: retired - see Midas (/midas trades)",
            postsDump == "retired - see Midas (/midas trades)", tostring(postsDump))
        check("[1] ...and carries none of the log's retired counters",
            not has(text, "records=") and not has(text, "queued="), "records=/queued= found")
        -- QM-069: the header-mark line exists before the window is up, and says
        -- so instead of inventing a rect nobody drew.
        check("[1] the header line says the window is not built yet",
            has(text, "\nheader     : mark: window not built yet - open /fac, then /fac debug"),
            tostring(text:match("header     : ([^\n]*)")))
        -- QM-062: a FLOOR, not a snapshot. The old form compared the parsed
        -- major/minor to the literals 0 and 12, which would go red for a SHIP
        -- that ever reaches 1.0.0 -- the same "the gate is red for shipping"
        -- class this card removes. Rank the triple as a number (0.12.0 = 1200)
        -- and compare against the baseline, so only a version that goes
        -- BACKWARDS fails.
        local function rank(v)
            local a, b, c = tostring(v):match("^(%d+)%.(%d+)%.(%d+)")
            if not a then return nil end
            return tonumber(a) * 10000 + tonumber(b) * 100 + tonumber(c)
        end
        local vr = rank(ns.version)
        check("[1] version is at or above the 0.12.0 baseline (a floor, not a snapshot)",
            vr ~= nil and vr >= 1200, ns.version)
        check("[1] opens with the version header",
            text:sub(1, #("=== Facteur " .. ns.version .. " debug ===")) == "=== Facteur " .. ns.version .. " debug ===",
            text:match("^[^\n]*"))
        _G.__tocVersion = "9.9.9"
        check("[1] a .toc/code version mismatch is visible in the header",
            has(ns.Debug.Build(), "=== Facteur 9.9.9 (core " .. ns.version .. ") debug ==="),
            ns.Debug.Build():match("^[^\n]*"))
        _G.__tocVersion = ns.version
        check("[1] client line reads interface 16001", has(text, "interface 16001"),
            text:match("client     : ([^\n]*)"))
        -- QM-031: one cell -- the bank alt -- and no (professions=...) column.
        check("[1] no roles prints one dash for the bank alt", has(text, "roles      : bank=-"),
            text:match("roles      : (%S+)"))
        check("[1] QM-031: no professions column in the dump", not has(text, "professions="),
            text:match("professions=(%S*)"))
        check("[1] never scanned says so instead of guessing",
            has(text, "scan       : bags=? slots=?/? items=? unclassified=? unknownItemInfo=?")
            and has(text, "no scan yet"), text:match("scan       : ([^\n]*)"))
        check("[1] cold price coverage prints", has(text,
            "prices     : auc=0 none=0 seen=0 priced=0 via=link:0 id:0 auctionator=no"))
        check("[1] mailbox closed: canFill=false with a reason",
            has(text, "canFill=false reason=open a mailbox first"), text:match("mail       : ([^\n]*)"))
        check("[1] money prints method=none", has(text, "prepared=0 method=none"))
        check("[1] errors: 0 handled", has(text, "errors     : 0 handled by ns.Call since login"),
            text:match("errors     : ([^\n]*)"))
        check("[1] no 'nil' leaks into the text", not hasWord(text, "nil"), text:match("[^\n]*%f[%w]nil%f[%W][^\n]*"))

        -- Scanned, but the bags are empty: normal, and printed as zeros.
        ns.Judge:Verdicts()
        local ok2, text2 = pcall(ns.Debug.Build)
        check("[1] empty bags after a scan still dump", ok2 and has(text2, "bags=0 slots=0/0 items=0 unclassified=0 unknownItemInfo=0"),
            ok2 and text2:match("scan       : ([^\n]*)") or text2)
    end

    -- ================================================================== 2
    -- Hostile: every game call throws and the saved data is garbage. The dump
    -- must still return every header.
    reset()
    override("GetTime", function() return clock end)
    for _, name in ipairs({ "GetBuildInfo", "GetZoneText", "GetRealmName", "InCombatLockdown",
        "UnitName", "GetProfessions", "GetProfessionInfo", "HasSendMailItem", "GetSendMailMoney" }) do
        override(name, function() error("boom from " .. name) end)
    end
    override("C_AddOns", { GetAddOnMetadata = function() error("boom metadata") end })
    do
        local ns = loadFresh(files)
        ns.db.roles = "garbage"
        ns.db.overrides = 42
        ns.db.keepCounts = "x"
        ns.db.goldKeep = "lots"
        ns.Judge.last = { at = "never", layout = "bad", rows = { "junk", { entry = "junk" },
            { verdict = {}, entry = { count = "many", itemID = {} } }, {} } }
        ns.Prices.Status = function() error("price boom") end
        ns.Mail.CanFill = function() error("mail boom") end
        ns.Mail.lastFill = "x"
        ns.Mail.lastMoney = 7
        ns.CallStats = function() error("stats boom") end
        _G.UISpecialFrames = "oops"
        local ok, text = pcall(ns.Debug.Build, "mail")
        check("[2] hostile client + garbage data: Build still returns", ok and type(text) == "string", text)
        local ordered, why = inOrder(ok and text or "")
        check("[2] every header survives, failed sections say so", ordered, why)
        check("[2] a failed section is reported, not hidden", has(text, "<section failed:"))
        ns.db = nil
        local ok3, text3 = pcall(ns.Debug.Build)
        check("[2] even with ns.db gone", ok3 and (inOrder(ok3 and text3 or "")), text3)
        local realPrint = _G.print
        _G.print = function() end
        local ok4 = pcall(ns.Debug.Run, "mail")
        _G.print = realPrint
        check("[2] Run (chat + window) does not throw either", ok4)
    end

    -- ================================================================== 8
    -- QM-138: every line a Diagnostics button prints to chat starts with the
    -- loaded version, and the Dump says which Lua is running next to the toc the
    -- client read (a hot file swap without /reload makes them differ).
    -- It runs BEFORE [3]-[7] on purpose: those sections read a healthy Dump's
    -- sections, so a mutant that makes the Dump fail whole crashes them -- and a
    -- suite that dies before this block cannot judge the guard it exists for.
    reset()
    override("GetTime", function() return clock end)
    override("InCombatLockdown", function() return false end)
    local function tocStub()
        return function(addon, field)
            if addon == "Facteur" and field == "Version" then return _G.__tocVersion end
        end
    end
    override("C_AddOns", { GetAddOnMetadata = tocStub() })
    _G.FacteurDB = {}
    do
        local ns = loadFresh(files)
        _G.__tocVersion = ns.version
        local realPrint = ns.Print
        local said = {}
        local function capture() ns.Print = function(t) said[#said + 1] = tostring(t) end end
        local V = ns.version
        local SHAPE = "Facteur " .. V .. " | "

        -- (2) ONE choke point, and it reads the version, it does not bake it in.
        check("[8] ONE formatter owns the Diagnostics shape (ns.DebugLine)",
            type(ns.DebugLine) == "function")
        said = {}; capture()
        local full = ns.DebugLine("post probe: x")
        check("[8] the helper returns `Facteur <version> | <text>`",
            full == SHAPE .. "post probe: x", full)
        check("[8] ...and hands ns.Print the version (ns.Print's brand is the word)",
            said[1] == V .. " | post probe: x", said[1])
        local savedVersion = ns.version
        ns.version = "9.9.9-sentinel"
        said = {}; capture()
        full = ns.DebugLine("x")
        check("[8] the prefix follows ns.version, no hard-coded string",
            full == "Facteur 9.9.9-sentinel | x" and said[1] == "9.9.9-sentinel | x", full)
        -- (c) a missing version reads `?` and never throws.
        ns.version = nil
        said = {}; capture()
        local okv, linev = pcall(ns.DebugLine, "x")
        check("[8] a missing ns.version reads `Facteur ? |` and does not throw",
            okv and linev == "Facteur ? | x" and said[1] == "? | x", linev)
        ns.version = ""
        check("[8] ...an empty one reads `?` too", ns.DebugLine("x") == "Facteur ? | x")
        ns.version = savedVersion

        -- (3) the Dump's loaded line: the RUNNING version, the toc, the client.
        local dump = ns.Debug.Build()
        local LOADED = "\nloaded     : " .. V .. "  toc=" .. V .. "  build=1.60.1"
        check("[8] the Dump has a `loaded` line under the header (version, toc, build)",
            has(dump, LOADED), dump:match("\nloaded[^\n]*"))
        check("[8] ...and it is the SECOND line, right under the header",
            dump:find("\n", 1, true) and dump:sub(1, dump:find("\n", 1, true))
                and dump:match("^[^\n]*\n(loaded[^\n]*)") ~= nil,
            dump:sub(1, 120))
        check("[8] the loaded line is idempotent (two dumps, same bytes)",
            ns.Debug.Build() == dump)
        _G.__tocVersion = "9.9.9"
        local mism = ns.Debug.Build()
        check("[8] the loaded line shows the RUNNING version and the toc separately",
            has(mism, "\nloaded     : " .. V .. "  toc=9.9.9  build=1.60.1"),
            mism:match("\nloaded[^\n]*"))
        check("[8] ...while the header still names the toc mismatch",
            has(mism, "=== Facteur 9.9.9 (core " .. V .. ") debug ==="))
        _G.__tocVersion = V
        -- (ME) the toc read throws: still a loaded line, toc=? and no error.
        override("C_AddOns", { GetAddOnMetadata = function() error("the toc read threw") end })
        local okT, thrown = pcall(ns.Debug.Build)
        check("[8] a throwing toc read still prints loaded ... toc=? ... and never throws",
            okT and has(thrown, "\nloaded     : " .. V .. "  toc=?  build=1.60.1"),
            okT and thrown:match("\nloaded[^\n]*") or thrown)
        override("C_AddOns", { GetAddOnMetadata = tocStub() })

        -- (a) the three probes: their chat line carries the version.
        local function probeOk(name, line)
            return type(line) == "string" and line:sub(1, #SHAPE) == SHAPE
                and has(line, name .. " probe:")
        end
        -- QM-174: the Scan probe (M.Probe, a read of auction 0 of the replicate
        -- list) died with the recorder, and so did its two pins here: the line
        -- no longer exists. The Posts and Post probes below are unchanged.
        check("[8] the Scan probe is gone from the market module", ns.Market.Probe == nil)
        said = {}; capture()
        local postLine = ns.Posting.Probe()
        check("[8] the Post probe line starts with `Facteur <version> |`",
            probeOk("post", postLine), postLine)
        check("[8] ...and its chat copy matches", ("Facteur " .. tostring(said[1])) == postLine, said[1])

        -- (b)+(e) EVERY Diagnostics button: the hand list IS the set on the popup,
        -- and every line those clicks print wears the prefix. A new button with an
        -- unprefixed print, or a button missing from this list, fails here.
        -- QM-174: "Scan probe", "Market tip: " and "Panel market: " left the
        -- popup with the recorder / tooltip block / panel market view.
        -- QM-175: "Posts probe" left with the own-auction log.
        local HAND = { "Dump", "Mail", "Self-test", "Recorder: ",
            "Post probe", "Drag trace: ", "Drag dump", "Copy" }
        local popped = ns.DebugMenu.Popup()
        local buttons = {}
        for _, child in ipairs(rawget(popped, "__children") or {}) do
            if child.__kind == "Button" and rawget(child, "__qmClose") == nil then
                buttons[#buttons + 1] = child
            end
        end
        check("[8] the popup's button count equals the hand list",
            #buttons == #HAND, ("%d buttons, %d listed"):format(#buttons, #HAND))
        local matched = 0
        for _, child in ipairs(buttons) do
            local label = tostring(child.__text or "")
            for _, want in ipairs(HAND) do
                if label == want or (#want > 0 and want:sub(-1) == " "
                    and label:sub(1, #want) == want) then matched = matched + 1 end
            end
        end
        check("[8] every button on the popup is one the hand list names", matched == #HAND,
            ("%d of %d matched"):format(matched, #HAND))
        said = {}; capture()
        local allClicked = true
        for _, child in ipairs(buttons) do
            if type(child.__scripts.OnClick) ~= "function" then allClicked = false end
            local okClick = pcall(child.__scripts.OnClick, child)
            if not okClick then allClicked = false end
        end
        ns.Print = realPrint
        check("[8] every Diagnostics button clicks without error", allClicked)
        check("[8] every line they printed starts with `Facteur <version> |`",
            #said > 0 and (function()
                for _, line in ipairs(said) do
                    if ("Facteur " .. tostring(line)):sub(1, #SHAPE) ~= SHAPE then return false end
                end
                return true
            end)(), table.concat(said, " || "))

        -- (f) the ordinary (non-debug) ns.Print prefix is untouched.
        local printed = {}
        local savedOut = _G.print
        _G.print = function(...)
            local parts = {}
            for i = 1, select("#", ...) do parts[#parts + 1] = tostring((select(i, ...))) end
            printed[#printed + 1] = table.concat(parts, " ")
        end
        ns.Print("ordinary line")
        _G.print = savedOut
        check("[8] ordinary ns.Print keeps its own prefix and gains no version",
            #printed == 1 and has(printed[1], "Facteur") and not has(printed[1], V),
            printed[1])
    end

    -- ================================================================== 3
    -- A fake bag of three items: one keepable, one mail, one the client has not cached.
    reset()
    override("GetTime", function() return clock end)
    override("GetZoneText", function() return "Ironforge" end)
    override("GetRealmName", function() return "Forever-Test" end)
    override("InCombatLockdown", function() return inCombat end)
    local reads = installBags({ [0] = { 1234, 2770, 99999 }, [1] = {}, [2] = {}, [3] = {}, [4] = {} })
    -- QM-124: Auctionator's price table: one ore at 50c (the only entry the
    -- bag could be priced from; the quest item and the uncached one never are).
    -- time() is the client's unix clock.
    override("time", function() return 1795821523 + 36 * 3600 end)
    override("Auctionator", InstallAuctionator({ prices = { ["2770"] = 50 } }))
    local nsBag
    do
        local ns = loadFresh(files)
        nsBag = ns
        ns.Alts:Set("bank", "Brigid")
        -- QM-023: ore has no automatic profession route any more, so the mail
        -- row this block exercises is the PLAYER's own classification (a real
        -- path: right-click a row -> Mail <toon>). Without it the dump would
        -- show three rows with nothing to fill, and [5]'s closed-mailbox case
        -- below would test the wrong refusal.
        ns.Judge:SetOverride(2770, "mail", "Brigid")
        local cold = ns.Debug.Build()
        check("[3] cold price tally: nothing asked yet, and the addon is readable",
            has(cold, "prices     : auc=0 none=0 seen=0 priced=0 via=link:0 id:0 auctionator=yes"),
            cold:match("prices     : ([^\n]*)"))
        check("[3] READ-ONLY: building the dump asked no price", ns.Prices.Status().seen == 0)
        clock = 2000
        ns.Judge:Verdicts()                 -- the window's Rescan
        clock = 2034
        for k in pairs(reads) do reads[k] = 0 end
        local before = serialize(ns.db)
        local text = ns.Debug.Build()
        local after = serialize(ns.db)

        check("[3] keepable item: keep line", has(text, "keep 1x 1234 Quest MacGuffin -> - [Quest item]"),
            text:match("verdicts[^\n]*\n([^\n]*)"))
        check("[3] mail item: the row the player classified mails to the blacksmith",
            has(text, "mail 1x 2770 Copper Ore -> Brigid [You set this]"))
        check("[3] unknown item: still listed, left alone",
            has(text, "look 1x 99999 Mystery Thing -> - [Leave it]"))
        check("[3] scan line: layout, items, unclassified, unknownItemInfo, age",
            has(text, "bags=1 slots=3/3 items=3 unclassified=1 unknownItemInfo=1  age=34s"),
            text:match("scan       : ([^\n]*)"))
        check("[3] verdicts header says how many were judged", has(text, "(first 40, one line each)  judged=3"))
        -- QM-124 re-pin: the prices line carries the coverage of the last judged
        -- pass (auc/none per distinct item, seen/priced for the same pass) and
        -- whether Auctionator is readable. The bag here holds one uncached item
        -- (99999), so one item was asked and none was priced; the ore row is the
        -- player's own override and never reaches Compare.
        check("[3] warm price tally: one item asked, none priced",
            has(text, "prices     : auc=0 none=1 seen=1 priced=0 via=link:0 id:0 auctionator=yes"),
            text:match("prices     : ([^\n]*)"))
        check("[3] roles line names the bank alt (QM-031: the only role left)",
            has(text, "roles      : bank=Brigid"), text:match("roles      : (%S+)"))
        check("[3] READ-ONLY: the dump read no bag, link or item info",
            reads.slots == 0 and reads.info == 0 and reads.link == 0 and reads.itemInfo == 0
            and reads.instant == 0 and reads.pickup == 0,
            serialize(reads))
        check("[3] READ-ONLY: saved variables identical before and after", before == after)

        -- Rows past the first 40 are counted, not printed.
        local many = {}
        for i = 1, 45 do many[i] = { verdict = "keep", reason = "r", entry = { itemID = i, count = 1, name = "N" .. i, infoCached = true, classID = 7 } } end
        ns.Judge.last = { rows = many, at = 2000, layout = { bags = 1, total = 45, used = 45 } }
        local textMany = ns.Debug.Build()
        check("[3] 45 rows: first 40 printed, judged=45", has(textMany, "judged=45")
            and has(textMany, "keep 1x 40 N40") and not has(textMany, "keep 1x 41 N41"))

        -- Settings the dump reports.
        ns.Judge.last = nil
        ns.Judge:Verdicts()
        ns.Judge:SetOverride(765, "keep")
        ns.Judge:SetOverride(2770, "mail", "Mara")
        ns.Judge:SetKeepCount(2589, 5)
        ns.Gold.SetKeep("100")
        local text2 = ns.Debug.Build()
        check("[3] overrides listed by item id", has(text2, "overrides  : 2 (first 10: 765 -> keep [-]; 2770 -> mail [Mara])"),
            text2:match("overrides  : ([^\n]*)"))
        check("[3] keep line: caps and account gold-keep",
            has(text2, "keep       : 1 per character   gold-keep=1000000 (account; 100g 0s)"),
            text2:match("keep       : ([^\n]*)"))
        if type(ns.Gold.SetToonKeep) == "function" then
            -- Per-character keep (QM-001) wins over the account amount; the dump says which applies.
            ns.Gold.SetToonKeep("200")
            check("[3] keep line: this toon's own amount wins, source named",
                has(ns.Debug.Build(), "gold-keep=2000000 (toon; 200g 0s)  account=1000000"),
                ns.Debug.Build():match("keep       : ([^\n]*)"))
        end
    end

    -- ================================================================== 4
    -- ns.Call failures are recorded and surface in errors:.
    reset()
    override("GetTime", function() return clock end)
    do
        local ns = loadFresh(files)
        local stats = ns.CallStats()
        check("[4] a clean start has no failures", stats.errors == 0 and stats.missing == 0)

        local a, b, c = ns.Call(function() return 1, nil, 3 end)
        check("[4] ns.Call keeps a nil in the middle of the returns", a == 1 and b == nil and c == 3,
            tostring(a) .. "," .. tostring(b) .. "," .. tostring(c))
        check("[4] ns.Call on a throwing function returns nil", ns.Call(function() error("kaboom", 0) end) == nil)
        local text = ns.Debug.Build()
        check("[4] the failure appears in errors:", has(text, "errors     : 1 handled by ns.Call since login"),
            text:match("errors     : ([^\n]*)"))
        check("[4] ...with its message", has(text, "last: <function>: kaboom"), text:match("last: ([^\n]*)"))

        local function boom() error("same", 0) end
        ns.Call(boom) ns.Call(boom)
        local ring = ns.CallStats().ring
        check("[4] a repeated failure is one entry counted twice",
            #ring == 2 and ring[2].n == 2 and ns.CallStats().errors == 3,
            #ring .. "/" .. tostring(ring[#ring] and ring[#ring].n) .. "/" .. ns.CallStats().errors)
        check("[4] ...and printed as x2", has(ns.Debug.Build(), "last: <function>: same x2"))

        for i = 1, 12 do ns.Call(function() error("distinct " .. i, 0) end) end
        ring = ns.CallStats().ring
        local text3 = ns.Debug.Build()
        check("[4] the ring keeps only the last 10", #ring == 10, #ring)
        check("[4] the counter keeps counting past the ring", ns.CallStats().errors == 15, ns.CallStats().errors)
        check("[4] the newest is the one printed as last", has(text3, "last: <function>: distinct 12"))
        check("[4] older ones are listed as prev:", has(text3, "prev: <function>: distinct 11"))

        ns.Call("Definitely_Not_An_API")
        ns.Call({ "C_Nope.Missing", "Also_Missing" })
        ns.Call("Definitely_Not_An_API")
        local text4 = ns.Debug.Build()
        check("[4] a missing API is counted apart from errors",
            has(text4, "missing-api calls=3") and has(text4, "Definitely_Not_An_API(2x)")
            and has(text4, "C_Nope.Missing/Also_Missing(1x)"), text4:match("missing: ([^\n]*)"))

        local before = ns.CallStats().errors + ns.CallStats().missing
        ns.Debug.Build() ns.Debug.Build("mail")
        check("[4] building the dump does not change the counts it reports",
            ns.CallStats().errors + ns.CallStats().missing == before)

        local okP, errP = ns.PCall(function() error("pc", 0) end)
        local okQ, valQ = ns.PCall(function() return 42 end)
        check("[4] ns.PCall tells throw from success", okP == false and errP == "pc" and okQ == true and valQ == 42)

        -- Who called: the first stack line that is not Core.lua (debugstack's text
        -- is undocumented on 16001, so this only trims).
        override("debugstack", function()
            return "Interface\\AddOns\\Facteur\\Core\\Core.lua:140: in function <Interface\\AddOns\\Facteur\\Core\\Core.lua:130>\n"
                .. "[C]: in function `pcall'\n"
                .. "Interface\\AddOns\\Facteur\\Logic\\Mail.lua:245: in function <Interface\\AddOns\\Facteur\\Logic\\Mail.lua:200>\n"
        end)
        ns.Call(function() error("traced", 0) end)
        check("[4] the caller is named, past Core.lua and [C]",
            has(ns.Debug.Build(), "last: <function>: traced  @ Logic\\Mail.lua:245"),
            ns.Debug.Build():match("last: ([^\n]*)"))
        override("debugstack", function() error("no stack for you") end)
        ns.Call(function() error("untraced", 0) end)
        check("[4] a throwing debugstack costs nothing but the caller line",
            has(ns.Debug.Build(), "last: <function>: untraced") and not has(ns.Debug.Build(), "untraced  @"))
    end

    -- ================================================================== 5
    -- The mail block with the mailbox closed (reuses the bag world: Brigid is due mail).
    do
        local ns = nsBag
        local ok, text = pcall(ns.Debug.Build, "mail")
        check("[5] mail block, mailbox closed: no error", ok and type(text) == "string", text)
        text = ok and text or ""
        check("[5] canFill=false with the reason", has(text, "canFill=false reason=open a mailbox first attachments=0/12 to=Brigid"),
            text:match("mail       : ([^\n]*)"))
        check("[5] the extra block is appended after the dump", text:find("=== end ===\n--- mail: last Fill() attempt ---", 1, true) ~= nil)
        check("[5] no attempt yet is said plainly", has(text, "attempt    : none yet this session"))
        check("[5] and so is the money path", has(text, "money      : no money mail prepared yet this session"))
        local okF, whyF = ns.Mail:Fill({ to = "Brigid", items = {} })
        check("[5] Fill refuses with the mailbox closed", okF == false and whyF == "open a mailbox first", tostring(whyF))
        local text2 = ns.Debug.Build({ mail = true })
        check("[5] the refused attempt is recorded", has(text2, "result     : refused: open a mailbox first"),
            text2:match("result     : ([^\n]*)"))
        check("[5] a plain dump carries no mail block", not has(ns.Debug.Build(), "--- mail:"))
    end

    -- ================================================================== 6
    -- Mailbox open: the driver, its record, the money path.
    reset()
    override("GetTime", function() return clock end)
    override("InCombatLockdown", function() return inCombat end)
    local reads6, locked6 = installBags({ [0] = { 2770, 2770, 1234 }, [1] = {}, [2] = {}, [3] = {}, [4] = {} })
    local timers = {}
    override("C_Timer", { After = function(_, fn) timers[#timers + 1] = fn end })
    local realPrint6 = _G.print
    _G.print = function() end          -- ns.Print chatter from Fill/FillMoney
    local function pump() for _ = 1, 40 do local t = table.remove(timers, 1) if not t then return end t() end end
    local attached, clickMode = {}, "take"
    override("CursorHasItem", function() return _G.__cursor ~= nil end)
    override("ClearCursor", function() _G.__cursor = nil end)
    override("HasSendMailItem", function(i) return attached[i] ~= nil end)
    override("ClickSendMailItemButton", function(i)
        if clickMode == "throw" then error("click exploded", 0) end
        if clickMode == "take" and _G.__cursor then
            attached[i] = _G.__cursor
            locked6[_G.__cursor[1] .. ":" .. _G.__cursor[2]] = true
            _G.__cursor = nil
        end
    end)
    do
        local ns = loadFresh(files)
        ns.Alts:Set("blacksmithing", "Brigid")
        -- QM-023: the two ore stacks are due mail by the PLAYER's own call
        -- (there is no automatic material->profession route any more).
        ns.Judge:SetOverride(2770, "mail", "Brigid")
        _G.MailFrame = CreateFrame("Frame", "MailFrame", UIParent)
        _G.SendMailNameEditBox = CreateFrame("EditBox", "SendMailNameEditBox", UIParent)
        _G.SendMailSubjectEditBox = CreateFrame("EditBox", "SendMailSubjectEditBox", UIParent)
        local to, items = ns.Judge:FirstDelivery()
        check("[6] two ore stacks are due to the blacksmith", to == "Brigid" and #items == 2, tostring(to) .. "/" .. tostring(items and #items))
        local before = ns.CallStats().errors

        local text0 = ns.Debug.Build()
        check("[6] mailbox open, idle: canFill=true", has(text0, "canFill=true reason=ok attachments=0/12 to=Brigid"),
            text0:match("mail       : ([^\n]*)"))
        check("[6] Build with the mailbox open touched no mail API", reads6.pickup == 0 and next(attached) == nil)

        local okFill = ns.Mail:Fill({ to = to, items = items })
        pump()
        local rec = ns.Mail.lastFill
        check("[6] Fill ran both stacks", okFill == true and rec and rec.attached == 2 and rec.result == "done: 2 attached",
            rec and tostring(rec.result))
        local text = ns.Debug.Build("mail")
        check("[6] attachments counted from the live mail page", has(text, "attachments=2/12"),
            text:match("mail       : ([^\n]*)"))
        check("[6] slot 1: bag/slot, pickup, click result, cursor, outcome",
            has(text, "slot       : #1 bag 0 slot 1 [Copper Ore]  picked=true  mail slot 1  ClickSendMailItemButton(1) ran  cursor-after=empty  -> attached"),
            text:match("slot       : ([^\n]*)"))
        check("[6] slot 2 went to the second stack (the first was locked)",
            has(text, "slot       : #2 bag 0 slot 2 [Copper Ore]  picked=true  mail slot 2  ClickSendMailItemButton(2) ran  cursor-after=empty  -> attached"))
        check("[6] the outcome line", has(text, "result     : done: 2 attached"))
        check("[6] filled-after reading", has(text, "filled right after the fill: 2/12"))
        check("[6] a clean fill swallowed no ns.Call errors", ns.CallStats().errors == before,
            ns.CallStats().errors .. " vs " .. before)

        -- The click that throws: recorded, counted, the driver unlocks.
        for i in pairs(attached) do attached[i] = nil end
        for k in pairs(locked6) do locked6[k] = nil end
        clickMode = "throw"
        ns.Mail:Fill({ to = to, items = items })
        pump()
        local textT = ns.Debug.Build("mail")
        check("[6] a throwing click is shown as THREW", has(textT, "ClickSendMailItemButton(1) THREW: click exploded"))
        check("[6] ...and counted in errors:", has(textT, "ClickSendMailItemButton") and ns.CallStats().errors == before + 1,
            ns.CallStats().errors)
        check("[6] ...the driver is not left locked", ns.Mail.filling == false)

        -- The click that does nothing: cursor still holds the stack.
        clickMode = "ignore"
        ns.Mail:Fill({ to = to, items = items })
        pump()
        local textI = ns.Debug.Build("mail")
        check("[6] a click that leaves the cursor full is stated",
            has(textI, "cursor-after=HELD  -> cursor still holding the item: not attached")
            and has(textI, "result     : stopped: the click did not take the stack"))
        clickMode = "take"

        -- Money path.
        local setMoney
        override("SetSendMailMoney", function(c) setMoney = c end)
        override("GetSendMailMoney", function() return setMoney or 0 end)
        local okM = ns.Mail:FillMoney("Brigid", 12345)
        local textM = ns.Debug.Build()
        check("[6] money via the setter: method=setter, copper prepared",
            okM == true and has(textM, "prepared=12345 method=setter") and setMoney == 12345,
            textM:match("money      : ([^\n]*)"))
        check("[6] money line shows what the client says it holds", has(textM, "live: GetSendMailMoney()=12345"))
        override("SetSendMailMoney", nil)
        local boxes = {}
        for _, name in ipairs({ "Gold", "Silver", "Copper" }) do
            boxes[name] = CreateFrame("EditBox", "SendMailMoney" .. name, UIParent)
        end
        ns.Mail:FillMoney("Brigid", 10203)
        local textB = ns.Debug.Build()
        check("[6] no setter: method=inputframe and the boxes are read back",
            has(textB, "prepared=10203 method=inputframe") and has(textB, "boxes=1g 2s 3c"),
            -- tostring: a Dump that failed whole has no money line, and a detail
            -- string must never abort the suite before the card's own block runs
            -- (QM-138's toc-throw mutant died here).
            tostring(textB:match("money      : ([^\n]*)")) .. " || "
                .. tostring(textB:match("live: ([^\n]*)")))
        inCombat = true
        local okC, whyC = ns.Mail:FillMoney("Brigid", 5)
        local textC = ns.Debug.Build("mail")
        check("[6] refused money (combat) is reported in the block",
            okC == false and has(textC, "money      : refused: not in combat  (asked 5 copper for Brigid)"), whyC)
        inCombat = false
        check("[6] zone line reports inCombat", has(ns.Debug.Build(), "inCombat=false  mailboxOpen=true"))
    end
    _G.print = realPrint6

    -- ================================================================== 7
    -- Wiring: the /fs button, the copy window, the slash command.
    reset()
    override("GetTime", function() return clock end)
    override("InCombatLockdown", function() return false end)
    installBags({ [0] = { 1234, 2770, 99999 }, [1] = {}, [2] = {}, [3] = {}, [4] = {} })
    local chat = {}
    _G.print = function(...)
        local parts = {}
        for i = 1, select("#", ...) do parts[#parts + 1] = tostring((select(i, ...))) end
        chat[#chat + 1] = table.concat(parts, " ")
    end
    local copied
    do
        local ns = loadFresh(files)
        ns.Alts:Set("blacksmithing", "Brigid")
        -- QM-023: one mail row so the copy window's dump has one (the player
        -- classified the ore), same as the bag blocks above.
        ns.Judge:SetOverride(2770, "mail", "Brigid")
        ns.Judge:Verdicts()
        ns.Settings:Open()
        local settings = _G.FacteurSettings
        local btn
        for _, kid in ipairs(rawget(settings, "__children")) do
            if kid.__kind == "Button" and kid:GetText() == "Copy debug" then btn = kid end
        end
        check("[7] /fs has a 'Copy debug' button", btn ~= nil)
        local dupes = 0
        for _, kid in ipairs(rawget(settings, "__children")) do
            if kid.__kind == "Button" and kid:GetText() == "Debug" then dupes = dupes + 1 end
        end
        check("[7] the old overlapping 'Debug' button is gone", dupes == 0, dupes)

        for i in pairs(chat) do chat[i] = nil end
        local okClick, errClick = pcall(function() btn.__scripts.OnClick(btn) end)
        check("[7] clicking it does not error", okClick, errClick)
        local win = _G.FacteurDebug
        local edit = _G.FacteurDebugEdit
        check("[7] the copy window opens", win ~= nil and win:IsShown() == true)
        local text = edit and edit:GetText() or ""
        check("[7] the box holds the whole dump", inOrder(text) and has(text, "mail 1x 2770 Copper Ore -> Brigid"))
        local seen = {}
        for _, n in ipairs(UISpecialFrames) do seen[n] = true end
        -- QM-028: the copy window is NOT in UISpecialFrames (CloseSpecialWindows()
        -- hides every entry: one ESC used to close the /fac window, the settings
        -- page and this dump together). It closes on its own X button instead.
        check("[7] the copy window is NOT in UISpecialFrames (ESC closes the window alone)",
            seen["FacteurDebug"] == nil)
        -- QM-030: the close button is a plain button whose single X is a
        -- FontString child, tagged __qmClose by Core's ns.CloseButton -- matched
        -- by that tag, not by GetText() on the button.
        local xBtn
        -- `win or {}`: a Dump that failed whole never opened the copy window, and
        -- a suite must report that (the check above) instead of dying on it --
        -- QM-138's toc-throw mutant reached [8] only after this guard.
        for _, kid in ipairs(rawget(win or {}, "__children") or {}) do
            if rawget(kid, "__qmClose") then xBtn = kid end
        end
        check("[7] ...positive control: it has its own Close button", xBtn ~= nil)
        if xBtn then
            local okX, errX = pcall(xBtn.__scripts.OnClick, xBtn)
            check("[7] ...and pressing it closes the copy window",
                okX and win:IsShown() == false, errX)
        end

        local prefixed, allPrefixed = 0, true
        for _, line in ipairs(chat) do
            if has(line, "|cff33ff99QM|r ") then prefixed = prefixed + 1 else allPrefixed = false end
        end
        -- one line per section, plus the opening and the closing line (QM-008 added "sections")
        local expectLines = #SECTION_HEADERS + 2
        check("[7] chat: one prefixed line per section (+ header + end = " .. expectLines .. ")",
            prefixed == expectLines and allPrefixed, prefixed .. " prefixed of " .. #chat)
        local chatText = table.concat(chat, "\n")
        check("[7] chat summarises the verdicts instead of dumping 40 lines",
            has(chatText, "3 judged (keep 1, mail 1, look 1)") and not has(chatText, "-> Brigid ["))

        -- Read-only box: typing snaps back.
        edit:SetText("hacked")
        edit.__scripts.OnTextChanged(edit, true)
        check("[7] typing into the box is undone", edit:GetText() == text)

        -- Copy button -> CopyToClipboard (restricted: it is called from the click).
        local copyBtn
        for _, kid in ipairs(rawget(win, "__children")) do
            if kid.__kind == "Button" and kid:GetText() == "Copy" then copyBtn = kid end
        end
        check("[7] the window has a Copy button", copyBtn ~= nil)
        _G.CopyToClipboard = function(t) copied = t; return #t end
        for i in pairs(chat) do chat[i] = nil end
        copyBtn.__scripts.OnClick(copyBtn)
        check("[7] Copy hands the full text to CopyToClipboard", copied == text)
        check("[7] ...and says how much it copied", has(table.concat(chat, "\n"), "copied " .. #text .. " characters"))
        _G.CopyToClipboard = function() error("restricted", 0) end
        for i in pairs(chat) do chat[i] = nil end
        local okR = pcall(function() copyBtn.__scripts.OnClick(copyBtn) end)
        check("[7] a refusing clipboard falls back to Ctrl+C, no error",
            okR and has(table.concat(chat, "\n"), "press Ctrl+C"))
        _G.CopyToClipboard = nil
        for i in pairs(chat) do chat[i] = nil end
        local okN = pcall(function() copyBtn.__scripts.OnClick(copyBtn) end)
        check("[7] no clipboard call at all: still no error", okN and has(table.concat(chat, "\n"), "Ctrl+C"))

        -- Refresh re-reads (cached) state; it does not rescan.
        local refreshBtn
        for _, kid in ipairs(rawget(win, "__children")) do
            if kid.__kind == "Button" and kid:GetText() == "Refresh" then refreshBtn = kid end
        end
        check("[7] Refresh button exists and works", refreshBtn ~= nil and pcall(refreshBtn.__scripts.OnClick, refreshBtn))

        -- Slash.
        local slash = SlashCmdList["FACTEUR"]
        win:Hide()
        slash("debug")
        check("[7] /fac debug opens the window", _G.FacteurDebug:IsShown() == true)
        check("[7] /fac debug has no mail block", not has(_G.FacteurDebugEdit:GetText(), "--- mail:"))
        slash("debug mail")
        check("[7] /fac debug mail appends the mail block", has(_G.FacteurDebugEdit:GetText(), "--- mail: last Fill() attempt ---"))
        check("[7] ...and the window reads the closed mailbox", has(_G.FacteurDebugEdit:GetText(), "canFill=false"))
        for i in pairs(chat) do chat[i] = nil end
        slash("debug open")
        local openText = table.concat(chat, "\n")
        check("[7] /fac debug open still runs the autocomplete report", has(openText, "pool:") and has(openText, "handler ran="), openText:sub(1, 200))
        for i in pairs(chat) do chat[i] = nil end
        slash("debug settings")
        check("[7] /fac debug settings prints the report without forcing it open",
            has(table.concat(chat, "\n"), "pool:") and not has(table.concat(chat, "\n"), "handler ran="))
        for i in pairs(chat) do chat[i] = nil end
        slash("debug wat")
        check("[7] an unknown argument prints usage", has(table.concat(chat, "\n"), "/fac debug [mail | drag | settings | open]"))
        check("[7] /fac (no args) still toggles the main window", pcall(slash, ""))
        -- t_eb2fc058 (TEMPORARY): the ITEMS row drag trace is armable, printable
        -- and clearable from the slash the player types, and the full dump
        -- carries its state as one line.
        for i in pairs(chat) do chat[i] = nil end
        slash("debug drag on")
        check("[7] /fac debug drag on arms the temporary drag trace",
            has(table.concat(chat, " | "), "drag trace ON"), table.concat(chat, " | "))
        local dragDump = ns.Debug.Build()
        check("[7] ...and the full dump carries one drag line",
            has(dragDump, "drag       : trace=ON attempts=0 points=0/"),
            tostring(dragDump:match("drag       : [^|]*")))
        for i in pairs(chat) do chat[i] = nil end
        slash("debug drag")
        local box = _G.FacteurDebugEdit and _G.FacteurDebugEdit:GetText() or ""
        check("[7] /fac debug drag prints the labelled block and the empty-buffer sentence",
            has(box, "--- drag: ITEMS row drag trace (temporary) ---") and has(box, "trace=ON")
            and has(box, "no points yet") and has(box, "--- end drag ---"), box:sub(1, 160))
        for i in pairs(chat) do chat[i] = nil end
        slash("debug drag off")
        check("[7] /fac debug drag off disarms it", has(table.concat(chat, " | "), "drag trace off"))
        for i in pairs(chat) do chat[i] = nil end
        slash("debug drag clear")
        check("[7] /fac debug drag clear empties it", has(table.concat(chat, " | "), "drag trace cleared"))
        -- QM-069: with the window up, the header line carries the REAL rect --
        -- 16 px badge, 16 px inset, 16 device px at uiScale 1.0 -- so the next
        -- "I can't see the logo" is answered by a paste, not a screenshot.
        local built = ns.Debug.Build()
        check("[7] /fac debug reports the header mark's size, place and device px",
            has(built, "\nheader     : mark 16.0x16.0 UI at (16.0, -11.5) -> 16 device px"),
            tostring(built:match("header     : ([^\n]*)")))
    end

    _G.print = out
    reset()
    out(("\n%d passed, %d failure(s)"):format(passes, failures))
    if failures > 0 then error("debug harness failures: " .. failures) end
end

_G.RUN = run
