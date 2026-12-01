-- goldtransfers.lua -- QM-060 evidence: money in transit is not a loss.
-- Run AFTER harness.lua (strict widget/API stub); it replaces RUN, so it runs
-- alone:
--
--   node run.js <addonDir> harness.lua goldtransfers.lua
--
-- Blocks:
--   [1] the ledger itself: Add/Open/InTransit/Destinations, oldest-first, a
--       half-written row is not money, the money text.
--   [2] capture: MAIL_SEND_SUCCESS records the stashed amount (the client zeroes
--       the field on success), a live field is read too, self-sends / empty
--       amounts / strangers are skipped AND said out loud in /fac debug, the
--       stash is spent by the send that uses it.
--   [3] the account total: the reported cliff -- Brinwen down 14g 50s, Amelia
--       stale, the total unchanged, the sample carrying the transit, the drawn
--       bucket not a drop.
--   [4] settle: only the DESTINATION clears a transfer, a purse that does not
--       cover it leaves it open, a purse that covers one of two sends clears one,
--       a cleared transfer never moves the total.
--   [5] expiry: past 30 days, dropped once with the chat line, total drops too.
--   [6] the chart: one hollow cap on the bucket that carries the transfer, at the
--       stack's own top, accent .10 + 1px outline; sub-4px takes the solid
--       branch; the tooltip names it and adds no swatch; after reconciliation no
--       bucket keeps a ghost cap.
--   [7] /fac debug: the one transfers line, and the strangers it skipped.
--   [8] wiring: the file is in the toc and in run.js, and it creates no frame of
--       its own (the events ride GoldGraph's boot frame); the toc and
--       ns.version AGREE and both parse x.y.z -- QM-062 replaced a frozen
--       "ships 0.26.3" literal, which went red on every release after it.

unpack = unpack or table.unpack

local out = print
local failures, passes = 0, 0
local function check(name, cond, detail)
    if cond then
        passes = passes + 1
        out("PASS  " .. name)
    else
        failures = failures + 1
        out("FAIL  " .. name .. (detail and (" :: " .. tostring(detail)) or ""))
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

local tipLines, tipCalls = {}, { owner = 0, show = 0, hide = 0 }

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
    local tip = _G.GameTooltip
    if tip then
        rawset(tip, "AddLine", nil); rawset(tip, "SetOwner", nil)
        rawset(tip, "Show", nil); rawset(tip, "Hide", nil)
    end
    tipLines = {}
    tipCalls = { owner = 0, show = 0, hide = 0 }
end

local frames = {}

--- The recorders a widget needs so the suite can read back what was drawn
--- (colours, sizes, anchors, text). Same idiom as tools/harness/goldgraph.lua.
local function wrapWidget(w)
    if rawget(w, "__qmWrapped") then return w end
    rawset(w, "__qmWrapped", true)
    local ct = w.CreateTexture
    w.CreateTexture = function(self, ...)
        local t = ct(self, ...)
        t.SetVertexColor = function(s, r, g, b, a) rawset(s, "__vc", { r, g, b, a }) end
        t.SetColorTexture = function(s, r, g, b, a) rawset(s, "__vc", { r, g, b, a }) end
        t.SetSize = function(s, ww, hh) rawset(s, "__size", { ww, hh }) end
        t.SetPoint = function(s, ...) rawset(s, "__pt", { ... }) end
        t.ClearAllPoints = function(s) rawset(s, "__pt", nil) end
        return t
    end
    local cfs = w.CreateFontString
    w.CreateFontString = function(self, ...)
        local fs = cfs(self, ...)
        fs.SetTextColor = function(s, r, g, b, a) rawset(s, "__tc", { r, g, b, a }) end
        fs.SetPoint = function(s, ...) rawset(s, "__pt", { ... }) end
        fs.ClearAllPoints = function(s) rawset(s, "__pt", nil) end
        return fs
    end
    w.SetSize = function(s, ww, hh) rawset(s, "__size", { ww, hh }) end
    w.SetPoint = function(s, ...) rawset(s, "__pt", { ... }) end
    return w
end

local function instrument()
    local base = _G.CreateFrame
    override("CreateFrame", function(kind, name, parent, template)
        local w = wrapWidget(base(kind, name, parent, template))
        frames[#frames + 1] = w
        return w
    end)
    wrapWidget(_G.GameTooltip)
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

local DAY, HOUR, MIN = 86400, 3600, 60
local T0 = math.floor(1796000000 / HOUR) * HOUR      -- an hour boundary
local clock = T0
local purse = 0
local chat = {}
local field = { copper = 0 }
local boxText = ""

local function keysOf(t)
    local list = {}
    for k in pairs(t or {}) do list[#list + 1] = k end
    table.sort(list)
    return list
end

local function plantSyndicator(characters)
    local data = { Characters = {} }
    for fullName, money in pairs(characters or {}) do
        data.Characters[fullName] = { money = money }
    end
    override("SYNDICATOR_DATA", data)
    override("Syndicator", { API = {
        GetAllCharacters = function() return keysOf(data.Characters) end,
        GetByCharacterFullName = function(name) return data.Characters[name] end,
    } })
    return data
end

--- The card's fixture, live: Brinwen (you, live purse) 17g 28s, Amelia stale at
--- 38s 1c, Nocturne 4g 11s. Syndicator plants all three; the live purse is the
--- authority for the toon you are on (QM-046).
local function world(files, purses)
    reset()
    frames = {}
    clock = T0
    purse = 0
    chat = {}
    field = { copper = 0 }
    boxText = ""
    instrument()
    override("time", function() return clock end)
    override("date", function(_, t) return "stamp@" .. tostring(t) end)
    override("GetMoney", function() return purse end)
    override("C_ChatInfo", { Print = function(t) chat[#chat + 1] = t end })
    -- the character you are on: first name + surname, like Forever's UnitName
    override("UnitName", function(unit)
        if unit == "player" then return "Brinwen", "Stonecursed" end
        return nil
    end)
    -- the send page: one amount, the same one Blizzard's Send reads, and a name box
    override("SendMailNameEditBox", { GetText = function() return boxText end })
    override("SendMailMoney", {})
    override("GetSendMailMoney", function() return field.copper end)
    override("MoneyInputFrame_GetCopper", function() return field.copper end)
    override("MoneyInputFrame_SetCopper", function(_, copper)
        field.copper = math.floor(tonumber(copper) or 0)
    end)
    local data = plantSyndicator(purses or {
        ["Brinwen-Forever"] = 172800, ["Amelia-Forever"] = 3801, ["Nocturne-Forever"] = 41100,
    })
    local tip = _G.GameTooltip
    local tipCount = 0
    rawset(tip, "__children", {})
    rawset(tip, "SetOwner", function() tipCalls.owner = tipCalls.owner + 1; tipCount = 0 end)
    rawset(tip, "NumLines", function() return tipCount end)
    rawset(tip, "AddLine", function(_, text)
        tipLines[#tipLines + 1] = text
        tipCount = tipCount + 1
        local fs = tip:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
        fs:SetText(text)
        _G["GameTooltipTextLeft" .. tipCount] = fs
    end)
    rawset(tip, "Show", function() tipCalls.show = tipCalls.show + 1 end)
    rawset(tip, "Hide", function() tipCalls.hide = tipCalls.hide + 1 end)
    local ns = loadFresh(files)
    return ns, data
end

-- ------------------------------------------------------------------ the send
local function fire(ns, event)
    local boot = ns.GoldGraph and ns.GoldGraph.boot
    return boot.__scripts.OnEvent(boot, event)
end

--- Model the client, in the client's own order: the amount sits on the send page,
--- MAIL_SEND_INFO_UPDATE fires while it is readable, SendMailFrame_Reset zeroes
--- the field, then MAIL_SEND_SUCCESS arrives (Blizzard_MailFrame/MailFrame.lua:144).
--- `live` skips the info event to prove the handler can read the field itself.
local function sendMoney(ns, to, copper, opts)
    opts = opts or {}
    boxText = to or ""
    field.copper = math.floor(tonumber(copper) or 0)
    if opts.live then
        fire(ns, "MAIL_SEND_SUCCESS")
        return
    end
    fire(ns, "MAIL_SEND_INFO_UPDATE")
    if not opts.keepField then field.copper = 0 end
    fire(ns, "MAIL_SEND_SUCCESS")
end

-- ------------------------------------------------------------------- readers
local function texts(frame, acc)
    acc = acc or {}
    for _, kid in ipairs(rawget(frame, "__children") or {}) do
        if rawget(kid, "__kind") == "FontString" then
            acc[#acc + 1] = { fs = kid, text = kid:GetText() }
        end
        texts(kid, acc)
    end
    return acc
end

local function findText(frame, needle)
    for _, t in ipairs(texts(frame)) do
        if type(t.text) == "string" and t.text:find(needle, 1, true) then return t.fs, t.text end
    end
end

--- Exact text anywhere under `frame` (the title band and the account line can
--- both read "21g 77s", so a substring search is not a pin).
local function textIs(frame, want)
    for _, t in ipairs(texts(frame)) do
        if t.text == want then return t.fs, t.text end
    end
end

local function texturesOf(frame)
    local list = {}
    for _, kid in ipairs(rawget(frame, "__children") or {}) do
        if rawget(kid, "__kind") == "Texture" then list[#list + 1] = kid end
    end
    return list
end

--- The bars the last draw laid out, with their SOLID segments (the hit frame's
--- own paint list -- the cap is deliberately not part of it: a hover must not
--- whiten money that is not a character).
local function shownBars()
    local list = {}
    for _, f in ipairs(frames) do
        if rawget(f, "__bar") and rawget(f, "__shown") == true then
            local segs, h = {}, 0
            for _, seg in ipairs(rawget(f, "__segs") or {}) do
                if seg.shown and not seg.gap then
                    local size = rawget(seg.tex, "__size")
                    segs[#segs + 1] = { tex = seg.tex, h = size and size[2] or 0, vc = rawget(seg.tex, "__vc") }
                    h = h + (size and size[2] or 0)
                end
            end
            list[#list + 1] = { hit = f, segs = segs, h = h, bar = rawget(f, "__bar") }
        end
    end
    return list
end

--- The cap frame a bar owns (the only child FRAME of the hit frame), and its
--- textures in creation order: fill, top rule, then the four border edges.
local function capOf(hit)
    for _, kid in ipairs(rawget(hit, "__children") or {}) do
        if rawget(kid, "__kind") == "Frame" then return kid end
    end
end

local function capTextures(cap)
    local fill, rule, edges = nil, nil, {}
    local i = 0
    for _, kid in ipairs(rawget(cap, "__children") or {}) do
        if rawget(kid, "__kind") == "Texture" then
            i = i + 1
            if i == 1 then fill = kid elseif i == 2 then rule = kid else edges[#edges + 1] = kid end
        end
    end
    return fill, rule, edges
end

local function near(a, b)
    return type(a) == "number" and type(b) == "number" and math.abs(a - b) < 1e-6
end

local function win() return _G.FacteurGoldGraph end

-- ---------------------------------------------------------------------- RUN
local function run(files)
    -- ============================================ [1] the ledger's own arithmetic
    do
        local ns = world(files)
        local T = ns.Transfers
        check("[1] the transfer module is there and the ledger starts empty",
            type(T) == "table" and T.InTransit() == 0)

        local entry = T.Add("Brinwen Stonecursed", "Amelia Bankerson", 145000, T0)
        check("[1] Add keeps { from, to, copper, at } in the saved ledger",
            entry ~= nil and ns.db.transfers[1] == entry and entry.from == "Brinwen Stonecursed"
            and entry.to == "Amelia Bankerson" and entry.copper == 145000 and entry.at == T0)
        check("[1] in transit is that copper", (T.InTransit()) == 145000)

        T.Add("Brinwen", "Nocturne", 2000, T0 - 60)
        T.Add("Brinwen", "Amelia", 1500, T0 + 60)
        local copper, count, oldest = T.InTransit()
        check("[1] every open entry counts, and the oldest send is reported",
            copper == 148500 and count == 3 and oldest == T0 - 60, copper .. "/" .. count)
        local names, sum = T.Destinations()
        check("[1] destinations are named once each and summed",
            #names == 2 and sum == 148500 and names[1] == "Nocturne",
            table.concat(names, ",") .. "/" .. tostring(sum))

        -- a save can be half-written; a row without a recipient or an amount is
        -- not money and must not inflate the total
        ns.db.transfers[#ns.db.transfers + 1] = { to = "Amelia", copper = 0, at = T0 }
        ns.db.transfers[#ns.db.transfers + 1] = { copper = 5000, at = T0 }
        ns.db.transfers[#ns.db.transfers + 1] = "junk"
        check("[1] a half-written row is not money", (T.InTransit()) == 148500, T.InTransit())
        check("[1] ...and the money text is the addon's own", T.Coin(145000) == "14g 50s", T.Coin(145000))
        check("[1] ...its age text is short and never negative",
            T.Age(30) == "30s" and T.Age(300) == "5m" and T.Age(7200) == "2.0h" and T.Age(-5) == "?",
            T.Age(30) .. "/" .. T.Age(300) .. "/" .. T.Age(7200) .. "/" .. T.Age(-5))
        check("[1] a transfer of 0 (or less) is never recorded",
            T.Add("Brinwen", "Amelia", 0, T0) == nil and T.Add("Brinwen", "Amelia", -5, T0) == nil
            and (T.InTransit()) == 148500, T.InTransit())
    end

    -- ============================================================== [2] capture
    do
        local ns = world(files)
        local T = ns.Transfers

        -- the card's path: the amount is on the page, the info event stashes it,
        -- the client zeroes the field, the success event records it
        sendMoney(ns, "Amelia", 145000)
        local open = T.Open()
        check("[2] MAIL_SEND_SUCCESS records the send from the STASH (the field is already 0)",
            #open == 1 and open[1].to == "Amelia" and open[1].copper == 145000,
            #open .. "/" .. tostring(open[1] and open[1].copper))
        check("[2] ...and names the sender from the character you are on",
            open[1] and open[1].from == "Brinwen Stonecursed", open[1] and open[1].from)
        check("[2] ...the amount really was zero when the event arrived",
            field.copper == 0)

        -- a live field (the handler's own read) is just as good
        sendMoney(ns, "Amelia Bankerson", 25000, { live = true })
        check("[2] a send captured from the live field is recorded too",
            #T.Open() == 2 and T.Open()[2].copper == 25000, #T.Open())

        -- a send to yourself is not a transfer
        sendMoney(ns, "Brinwen", 9000, { live = true })
        check("[2] a send to yourself is skipped", #T.Open() == 2 and T.info.self == 1,
            #T.Open() .. "/" .. T.info.self)

        -- an item-only letter carries no money
        sendMoney(ns, "Amelia", 0, { live = true })
        check("[2] a send with no money is skipped", #T.Open() == 2 and T.info.zero == 1,
            #T.Open() .. "/" .. T.info.zero)

        -- a gift to somebody else never enters the ledger
        sendMoney(ns, "Gandalf", 5000, { live = true })
        check("[2] a send to a character we do not track stays out of the ledger",
            #T.Open() == 2 and T.info.unknown == 1 and T.info.lastUnknown == "Gandalf",
            #T.Open() .. "/" .. tostring(T.info.lastUnknown))
        local dump = ns.Debug.Build()
        check("[2] ...and /fac debug names the recipient it could not account for",
            has(dump, "transfers: open=2") and has(dump, "unknown: Gandalf"),
            (dump:match("transfers:[^\n]*") or "no line"))

        -- the stash is spent by the send that used it: an item-only letter right
        -- after a money send must NOT inherit the old amount
        sendMoney(ns, "Amelia", 7000)
        local before = #T.Open()
        boxText = "Amelia"
        field.copper = 0
        fire(ns, "MAIL_SEND_SUCCESS")
        check("[2] the stash is spent by the send that used it (no inherited amount)",
            #T.Open() == before and before == 3, #T.Open() .. "/" .. before)
        check("[2] ...which the debug line counts as a skipped send",
            has(ns.Debug.Build(), "skipped="), ns.Transfers.Line())
    end

    -- ======================================================= [3] the account total
    do
        local ns = world(files)
        local T = ns.Transfers
        local G = ns.Gold
        local GG = ns.GoldGraph

        purse = 172800
        local snap = G.Snapshot()
        check("[3] before the send: Brinwen 17g 28s + Amelia 38s 1c + Nocturne 4g 11s",
            snap.total == 217701 and snap.per["Brinwen"] == 172800
            and snap.per["Amelia"] == 3801 and snap.per["Nocturne"] == 41100,
            tostring(snap.total))
        check("[3] ...the account total is 21g 77s 1c and nothing is in transit",
            GG.Model("7d", T0).total == 217701 and GG.Model("7d", T0).inTransit == 0)

        ns.db.goldHistory = {}
        local rowBefore = G.Sample(T0)
        check("[3] a sample before the send carries no transit",
            rowBefore and rowBefore.total == 217701 and rowBefore.inTransit == 0
            and rowBefore.known == 217701, rowBefore and rowBefore.total)

        -- the send: the purse drops, the ledger records it, Amelia is not logged in
        purse = 27800
        sendMoney(ns, "Amelia", 145000)
        check("[3] the send is in the ledger (14g 50s)", T.InTransit() == 145000)

        snap = G.Snapshot()
        check("[3] Brinwen really is down (2g 78s), Amelia still reads 38s 1c",
            snap.per["Brinwen"] == 27800 and snap.per["Amelia"] == 3801,
            tostring(snap.per["Brinwen"]) .. "/" .. tostring(snap.per["Amelia"]))
        check("[3] ...so the purses alone read 7g 27s 1c -- the reported 'loss'",
            snap.total == 72701, snap.total)

        local model = GG.Model("7d", T0 + HOUR)
        check("[3] the account total does NOT fall: 21g 77s 1c, 14g 50s of it in transit",
            model.total == 217701 and model.known == 72701 and model.inTransit == 145000,
            model.total .. "/" .. model.known .. "/" .. model.inTransit)

        local rowAfter = G.Sample(T0 + HOUR + 60)
        check("[3] the sample's total is the adjusted one, its per still the purses",
            rowAfter and rowAfter.total == 217701 and rowAfter.inTransit == 145000
            and rowAfter.known == 72701 and rowAfter.per["Brinwen"] == 27800,
            rowAfter and (rowAfter.total .. "/" .. rowAfter.inTransit))

        -- the chart: same total, same height -- no cliff
        local bars = G.Bucket(ns.db.goldHistory, 30)
        local heights = GG.Heights(bars, GG.PLOT_H, GG.MIN_BAR_H)
        check("[3] the bucket after the send is not a drop (equal total, equal height)",
            #bars == 2 and near(bars[1].total, bars[2].total) and near(heights[1], heights[2]),
            tostring(bars[1] and bars[1].total) .. "/" .. tostring(bars[2] and bars[2].total))

        -- and on screen: the account line states the addition
        clock = T0 + HOUR + 60
        ns.Settings:Open()
        ns.Tabs.Select("gold")
        local _, accountLine = findText(_G.FacteurGoldDetail, "account ")
        check("[3] the account line carries the in-transit addition",
            accountLine == "account 21g 77s (incl. 14g 50s in transit) · 2 samples · 7d · as of Syndicator",
            tostring(accountLine))
        local _, band = textIs(win(), "21g 77s")
        check("[3] ...and the title band reads the adjusted total", band == "21g 77s", tostring(band))

        -- the race this card exists for: PLAYER_MONEY samples the purse BEFORE the
        -- send event is seen, so the row is written with the drop and no transit.
        -- The send event repairs that row in place (Gold.Refresh).
        local nsR = world(files)
        purse = 172800
        clock = T0 - 20 * MIN
        nsR.db.goldHistory = {}
        nsR.Gold.Sample(clock)                    -- an old row, outside the sample gap
        clock = T0
        purse = 27800
        fire(nsR, "PLAYER_MONEY")                 -- the purse moved: a sample lands
        local raced = nsR.db.goldHistory[#nsR.db.goldHistory]
        check("[3] the purse sample can land first and write the drop",
            #nsR.db.goldHistory == 2 and raced.total == 72701 and (raced.inTransit or 0) == 0,
            #nsR.db.goldHistory .. "/" .. tostring(raced and raced.total))
        sendMoney(nsR, "Amelia Bankerson", 145000)
        local fixed = nsR.db.goldHistory[#nsR.db.goldHistory]
        check("[3] ...and the send event repairs that row in place (same stamp, adjusted total)",
            #nsR.db.goldHistory == 2 and fixed.t == T0 and fixed.total == 217701
            and fixed.inTransit == 145000 and fixed.known == 72701,
            tostring(fixed and fixed.t) .. "/" .. tostring(fixed and fixed.total))
    end

    -- ============================================================== [4] settle
    do
        local ns, data = world(files)
        local T = ns.Transfers

        purse = 172800
        T.Add("Brinwen Stonecursed", "Amelia Bankerson", 145000, T0)
        purse = 27800

        -- the destination still reads its stale purse
        data.Characters["Amelia-Forever"].money = 3801
        ns.Gold.Snapshot()
        check("[4] a destination purse that does not cover the amount keeps it open",
            #T.Open() == 1, #T.Open())

        -- the SENDER is flush again (a sale, another income): that is never
        -- evidence that the mail arrived -- only the destination's purse is
        purse = 300000
        ns.Gold.Snapshot()
        check("[4] the SENDER's purse is never evidence, even when it covers the amount",
            #T.Open() == 1, #T.Open())
        purse = 27800

        -- the destination's purse now covers it, and covers exactly it: the
        -- total must not move (the money was already counted, as transit)
        data.Characters["Amelia-Forever"].money = 3801 + 145000
        local snap = ns.Gold.Snapshot()
        check("[4] the destination holding the money clears the transfer",
            #T.Open() == 0 and T.InTransit() == 0, #T.Open())
        check("[4] ...and a cleared transfer never moves the total (21g 77s 1c)",
            snap.total == 217701, snap.total)
        check("[4] ...the ledger entry itself is gone from the save",
            #ns.db.transfers == 0, #ns.db.transfers)
        check("[4] ...and it is counted for /fac debug", T.info.reconciledToday == 1,
            T.info.reconciledToday)

        -- the card's number: her purse reads 15g 0s. It clears, and the total
        -- follows the PURSE that was read (21g 89s), never the ledger.
        local ns2, data2 = world(files)
        purse = 172800
        ns2.Transfers.Add("Brinwen", "Amelia", 145000, T0)
        purse = 27800
        data2.Characters["Amelia-Forever"].money = 150000
        local snap2 = ns2.Gold.Snapshot()
        check("[4] a destination purse of 15g 0s also clears it",
            #ns2.Transfers.Open() == 0, #ns2.Transfers.Open())
        check("[4] ...and the total is the purses that were read (21g 89s), not a guess",
            snap2.total == 218900, snap2.total)

        -- two sends to the same toon: one purse clears the OLDER one only
        local ns3, data3 = world(files)
        local T3 = ns3.Transfers
        purse = 172800
        T3.Add("Brinwen", "Amelia", 50000, T0)
        T3.Add("Brinwen", "Amelia", 95000, T0 + 60)
        purse = 27800
        data3.Characters["Amelia-Forever"].money = 50000
        ns3.Gold.Snapshot()
        local still = T3.Open()
        check("[4] one purse clears ONE of two sends to the same toon",
            #still == 1 and still[1].copper == 95000 and T3.InTransit() == 95000,
            #still .. "/" .. tostring(still[1] and still[1].copper))
        data3.Characters["Amelia-Forever"].money = 50000 + 95000
        ns3.Gold.Snapshot()
        check("[4] a purse that covers both clears both", #T3.Open() == 0, #T3.Open())
    end

    -- ============================================================== [5] expiry
    do
        local ns = world(files)
        local T = ns.Transfers
        purse = 27800

        T.Add("Brinwen", "Amelia", 145000, T0)
        check("[5] 29 days of mail age is still money in transit",
            T.Expire(T0 + 29 * DAY) == 0 and T.InTransit() == 145000 and #chat == 0, #chat)

        local dropped = T.Expire(T0 + 31 * DAY)
        check("[5] past the deadline it is dropped ONCE", dropped == 1 and #T.Open() == 0, tostring(dropped))
        check("[5] ...with one chat line naming the recipient",
            #chat == 1 and has(chat[1], "transfer to Amelia expired - was it returned?"),
            #chat > 0 and chat[1] or "no chat")
        check("[5] ...and the total drops with it", T.InTransit() == 0)

        local again = T.Expire(T0 + 40 * DAY)
        check("[5] ...and it is never reported twice", again == 0 and #chat == 1, #chat)

        -- the natural path: a purse read settles the ledger, so an expired entry
        -- goes with the same one chat line (and never reconciles into a purse)
        local ns2, data2 = world(files)
        local T2 = ns2.Transfers
        purse = 27800
        T2.Add("Brinwen", "Amelia", 145000, T0)
        data2.Characters["Amelia-Forever"].money = 150000
        clock = T0 + 31 * DAY
        local snap = ns2.Gold.Snapshot()
        check("[5] a purse read after the deadline drops it with the chat line",
            #T2.Open() == 0 and #chat == 1 and has(chat[1], "expired"), #chat)
        check("[5] ...and the total drops with it (the purse never absorbed it)",
            snap.total == 27800 + 150000 + 41100, snap.total)

        -- a corrupted row goes away silently (it was never counted)
        local ns3 = world(files)
        ns3.db.transfers = { "junk", { to = "", copper = 9, at = T0 } }
        check("[5] a half-written row is cleaned up without pretending it was money",
            ns3.Transfers.Expire(T0) == 0 and #ns3.db.transfers == 0 and #chat == 0, #chat)
    end

    -- ============================================================== [6] the chart
    do
        local ns, data6 = world(files)
        local GG = ns.GoldGraph
        local G = ns.Gold

        purse = 172800
        clock = T0
        ns.db.goldHistory = {}
        G.Sample(T0)
        purse = 27800
        -- 20 minutes later: outside the sample gap, so the row taken before the
        -- send is history and stays as it was (Gold.Refresh only repairs a row
        -- that was written moments ago)
        clock = T0 + 20 * MIN
        sendMoney(ns, "Amelia Bankerson", 145000)
        clock = T0 + 20 * MIN + HOUR
        G.Sample(clock)
        ns.Settings:Open()
        ns.Tabs.Select("gold")

        local bars = shownBars()
        check("[6] the plot draws one bar per sample", #bars == 2, #bars)
        local before, after = bars[1], bars[2]
        check("[6] the bucket with the transfer is the newest one",
            after and tonumber(after.bar.inTransit) == 145000 and tonumber(before.bar.inTransit) == 0,
            tostring(after and after.bar.inTransit))

        local info = GG.Info()
        -- the height the chart gave that bucket (the same Heights call the model
        -- made, on the same rows): stack + cap must add up to it exactly, which
        -- is what "the scale includes the cap" means in pixels
        local hAll = GG.Heights(G.Bucket(ns.db.goldHistory, 30), GG.PLOT_H, GG.MIN_BAR_H)[2]
        local cap = capOf(after.hit)
        check("[6] exactly one bucket wears a cap", info.caps == 1 and cap ~= nil, tostring(info.caps))
        check("[6] the untransferred bucket has none", capOf(before.hit) == nil)
        check("[6] the cap's base IS the top of the solid stack",
            cap and cap.__pt and near(cap.__pt[5], after.h),
            cap and cap.__pt and (tostring(cap.__pt[5]) .. "/" .. tostring(after.h)))
        check("[6] stack + cap are the bucket's drawn height (the cap sits inside the scale)",
            cap and cap.__size and near(after.h + cap.__size[2], hAll),
            cap and cap.__size and (tostring(after.h + cap.__size[2]) .. "/" .. tostring(hAll)))
        check("[6] ...and the cap's height is the in-transit share of that scale",
            cap and near(cap.__size[2],
                hAll - GG.HeightOf(72701, info.floor, info.ceiling, GG.PLOT_H, GG.MIN_BAR_H)),
            cap and tostring(cap.__size[2]))

        local fill, rule, edges = capTextures(cap or {})
        local accent = GG.SegRamp()[1]
        check("[6] the big cap is a hollow box: accent fill at alpha .10",
            fill and fill.__vc and near(fill.__vc[4], GG.CAP_FILL_ALPHA)
            and near(fill.__vc[1], accent[1]) and near(fill.__vc[2], accent[2])
            and near(fill.__vc[3], accent[3]),
            fill and fill.__vc and tostring(fill.__vc[4]))
        check("[6] ...with a 1px accent outline on all four edges",
            #edges == 4 and (function()
                for _, edge in ipairs(edges) do
                    if rawget(edge, "__shown") == false then return false end
                    -- Skin.Border anchors the top/bottom edges with a height and
                    -- the sides with a width: both are 1px
                    if not (near(edge.__h, 1) or near(edge.__w, 1)) then return false end
                    if not (edge.__vc and near(edge.__vc[1], accent[1])) then return false end
                end
                return true
            end)(), #edges)
        check("[6] ...and the small-cap rule stays hidden on that branch",
            rule ~= nil and rawget(rule, "__shown") == false)

        -- the tooltip: one line, naming the destination, and NO swatch
        for i = 1, #tipLines do tipLines[i] = nil end
        after.hit.__scripts.OnEnter(after.hit)
        check("[6] hovering the bucket names the money in transit",
            tipLines[2] == "in transit · 14g 50s → Amelia Bankerson", tostring(tipLines[2]))
        local chips = #texturesOf(_G.GameTooltip)
        check("[6] ...and it is not a character: the swatches are the three purses only",
            chips == 3, chips)
        for i = 1, #tipLines do tipLines[i] = nil end
        before.hit.__scripts.OnEnter(before.hit)
        check("[6] a bucket with nothing in transit says nothing about it",
            tipLines[2] == nil or not has(tipLines[2], "in transit"), tostring(tipLines[2]))
        after.hit.__scripts.OnLeave(after.hit)

        -- the sub-4px branch: a 100-copper transfer on a 21g account is a sliver,
        -- so it must take the solid branch (one wash + one rule)
        local per = { Brinwen = 172700, Amelia = 3801, Nocturne = 41100 }
        ns.db.goldHistory = {
            { t = clock - 2 * HOUR, total = 217601, known = 217601, inTransit = 0, chars = 3, per = per },
            { t = clock - HOUR, total = 217701, known = 217601, inTransit = 100, chars = 3, per = per },
        }
        ns.db.transfers = { { from = "Brinwen", to = "Amelia", copper = 100, at = clock - HOUR } }
        -- the destination must still be short of it, or the first purse read
        -- settles the ledger before anything is drawn
        data6.Characters["Amelia-Forever"].money = 50
        ns.Tabs.Select("items")
        ns.Tabs.Select("gold")
        local thin = capOf(shownBars()[2].hit)
        local thinFill, thinRule, thinEdges = capTextures(thin or {})
        check("[6] a cap under 4px tall takes the SOLID branch",
            thin and thin.__size and thin.__size[2] < GG.CAP_MIN_H and thin.__size[2] > 0,
            thin and thin.__size and tostring(thin.__size[2]))
        check("[6] ...one accent wash at .22", thinFill and thinFill.__vc and near(thinFill.__vc[4], GG.CAP_SOLID_ALPHA),
            thinFill and thinFill.__vc and tostring(thinFill.__vc[4]))
        check("[6] ...and one 1px accent rule on its top edge, no outline",
            thinRule and rawget(thinRule, "__shown") ~= false and near(thinRule.__h, 1)
            and (thinEdges[1] == nil or rawget(thinEdges[1], "__shown") == false),
            thinRule and (tostring(thinRule.__h) .. "/" .. tostring(rawget(thinRule, "__shown"))))

        -- after reconciliation no bucket keeps a ghost cap, and the bar is whole
        ns.db.transfers = {}
        ns.Tabs.Select("items")
        ns.Tabs.Select("gold")
        local settled = shownBars()
        local settledCap = capOf(settled[2].hit)
        check("[6] after reconciliation no bucket carries a cap",
            GG.Info().caps == 0 and (settledCap == nil or rawget(settledCap, "__shown") == false),
            tostring(GG.Info().caps))
        check("[6] ...and the bar is drawn whole again (the stack fills its total)",
            near(settled[2].h, GG.Heights(G.Bucket(ns.db.goldHistory, 30), GG.PLOT_H, GG.MIN_BAR_H)[2]),
            tostring(settled[2].h))
    end

    -- ========================================================= [7] /fac debug
    do
        local ns = world(files)
        local T = ns.Transfers
        purse = 27800
        T.Add("Brinwen", "Amelia", 145000, T0 - 3 * HOUR)
        clock = T0
        local dump = ns.Debug.Build()
        local line = dump:match("transfers:[^\n]*")
        check("[7] /fac debug carries one transfers line", line ~= nil, "no line")
        check("[7] ...with open, the money in transit, the age of the oldest and today's clears",
            has(line or "", "transfers: open=1 inTransit=14g 50s oldest=3.0h reconciledToday=0"),
            tostring(line))
        check("[7] ...and it sits in the gold section, right under the source",
            (function()
                local goldAt = dump:find("\ngold       : ", 1, true)
                local lineAt = dump:find("\n             transfers:", 1, true)
                local graphAt = dump:find("\ngoldgraph  : ", 1, true)
                return goldAt and lineAt and graphAt and goldAt < lineAt and lineAt < graphAt
            end)(), "order")
        check("[7] reading the dump did not change the ledger", #T.Open() == 1, #T.Open())
    end

    -- =============================================================== [8] wiring
    do
        local function srcText(name)
            for _, f in ipairs(type(SRC_TEXT) == "table" and SRC_TEXT or {}) do
                if f.name == name then return f.code end
            end
        end
        local toc = srcText("Facteur.toc")
        local transfers = srcText("Logic/Transfers.lua")
        local graph = srcText("UI/GoldGraph.lua")
        local _, tocHits = (toc or ""):gsub("Logic\\Transfers%.lua", "")
        check("[8] the toc ships Logic/Transfers.lua exactly once", tocHits == 1, tocHits)
        check("[8] ...after Logic/Gold.lua, so the sampler can see it",
            (toc or ""):find("Logic\\Gold%.lua") < (toc or ""):find("Logic\\Transfers%.lua"), "order")
        check("[8] the file creates NO frame of its own (the events ride the gold boot frame)",
            transfers ~= nil and not has(transfers, "CreateFrame"), "found CreateFrame")
        check("[8] ...and GoldGraph registers the send-page events on that frame",
            has(graph or "", 'RegisterEvent, boot, "MAIL_SEND_SUCCESS"')
            and has(graph or "", 'RegisterEvent, boot, "MAIL_SEND_INFO_UPDATE"')
            and has(graph or "", 'RegisterEvent, boot, "MAIL_SHOW"'), "missing event")
        -- QM-062: the version guard is the INVARIANT, not a snapshot. The deploy
        -- script reads `## Version:` out of the toc; the addon prints
        -- `ns.version` in its own header and version chip. Those two drifting
        -- apart is the release hazard, and a literal string here was a red gate
        -- on every release AFTER the one that shipped the suite (0.26.3 froze
        -- it, 0.26.4 failed it). A card that bumps the version is review's
        -- business, never a fixture's.
        -- SWEEP (QM-062): a check whose expected value is a literal version string
        -- has this same bug, so keep `grep -rn '"0\.2[0-9]\.' tools/harness/*.lua`
        -- empty. The one survivor reviewed by hand is debug.lua's header floor,
        -- which now ranks the triple as a number (a floor, not a snapshot).
        local ns = world(files)
        local tocVersion = (toc or ""):match("## Version:%s*([^\r\n]*)")
        tocVersion = tocVersion and tocVersion:match("^%s*(.-)%s*$") or nil
        local function semver(v)
            return type(v) == "string" and v:match("^%d+%.%d+%.%d+$") ~= nil
        end
        check("[8] the toc states a version that parses as x.y.z",
            semver(tocVersion), tostring(tocVersion))
        check("[8] ...and ns.version parses as x.y.z too",
            semver(ns.version), tostring(ns.version))
        check("[8] toc and ns.version agree (the deploy reads one, the addon prints the other)",
            tocVersion ~= nil and tocVersion == ns.version,
            ("toc=%s core=%s"):format(tostring(tocVersion), tostring(ns.version)))
    end

    out(("%d passed, %d failure(s)"):format(passes, failures))
    return failures
end

RUN = run
