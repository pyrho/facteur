-- goldcredit.lua -- QM-066 evidence: mailing yourself is a credit, not a dip.
-- Run AFTER harness.lua (strict widget/API stub); it replaces RUN, so it runs
-- alone:
--
--   node run.js <addonDir> harness.lua goldcredit.lua
--
-- The player's rule (0.26.6): "I still want money sent between toons to not
-- look like a dip ... Facteur will optimistically think that the money was
-- received (even though Syndicator data indicates otherwise)".
--
-- Blocks:
--   [1] the accumulator: one entry per TOON (Amelia and Amelia Bankerson are
--       one), two sends accumulate, a half-written row is not money, the money
--       text and the age text.
--   [2] the capture: MAIL_SEND_SUCCESS records the stashed amount (the client
--       zeroes the field on success), a live field is read too, self-sends /
--       empty amounts / strangers are skipped AND said out loud, the stash is
--       spent by the send that uses it.
--   [3] the account total: the player's real case -- Brinwen 17g 28s, Amelia
--       stale at 38s 1c, Nocturne 4g 11s, a 14g 50s send. Before and after the
--       send the total is 21g 77s 1c: the credit replaces the hole, the purses
--       really are down, the details row says where the extra came from, the
--       chart's bucket is not a drop, and the PLAYER_MONEY/MAIL_SEND_SUCCESS
--       race is repaired in place.
--   [4] settle: ONLY the destination's own reading clears a credit; a stale
--       reading that has not moved leaves it standing; a live read (the toon you
--       are on) always supersedes it; a cleared credit never moves the total.
--   [5] expiry: past 30 days, dropped ONCE with one chat line, and the total
--       stops carrying it.
--   [6] strangers and self-sends: a gift to a character the account does not
--       track is never credited; a mail to yourself is not a transfer at all.
--   [7] the chart: NO cap, no transit text, one bar per hour, the credited
--       hour's stack fills the bar, three visual states only.
--   [8] wiring: the module is in the toc and in run.js exactly once, it creates
--       no frame of its own, and NOTHING in src/ still mentions Transfers /
--       InTransit (the card's grep, as a check).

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

--- The recorders a widget needs so the suite can read back what was drawn.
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

-- QM-085: the shared funnel from harness.lua -- a file that throws at load is
-- named once (`LOAD error: <file>: <why>`) and the run is marked failed, so a
-- missing module can never look like a quiet `type=nil` in a later check.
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

local DAY, HOUR, MIN = 86400, 3600, 60
local T0 = math.floor(1796000000 / HOUR) * HOUR      -- an hour boundary
local clock = T0
local purse = 0
local me = "Brinwen"
local chat = {}
local field = { copper = 0 }
local boxText = ""

local function keysOf(t)
    local list = {}
    for k in pairs(t or {}) do list[#list + 1] = k end
    table.sort(list)
    return list
end

--- QM-067: the purses this account has already read, written into the saved
--- ledger in the shape Gold.PurseRead leaves behind (one entry per toon, keyed
--- by the first word of its name). Seeded AFTER the addon loads.
local function seedPurses(ns, purses, at)
    ns.db.purses = ns.db.purses or {}
    for fullName, copper in pairs(purses or {}) do
        local short = type(fullName) == "string" and (fullName:match("^([^%-]+)") or fullName) or ""
        local key = short ~= "" and short:lower() or nil
        if key then
            ns.db.purses[key] = { name = short, copper = copper, at = at or clock, src = "live" }
        end
    end
    return ns.db.purses
end

--- The card's fixture, live: Brinwen (you, live purse) 17g 28s, Amelia stale at
--- 38s 1c, Nocturne 4g 11s. The ledger holds all three; the live purse is the
--- authority for the toon you are on.
local function world(files, purses)
    reset()
    frames = {}
    clock = T0
    purse = 0
    me = "Brinwen"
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
        if unit == "player" then return me, "Stonecursed" end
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
    local ns = loadFresh(files)
    local book = seedPurses(ns, purses or {
        ["Brinwen-Forever"] = 172800, ["Amelia-Forever"] = 3801, ["Nocturne-Forever"] = 41100,
    })
    return ns, book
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

local function textIs(frame, want)
    for _, t in ipairs(texts(frame)) do
        if t.text == want then return t.fs, t.text end
    end
end

--- The bars the last draw laid out, with their SOLID segments (a credit adds no
--- texture: it is money already counted where it is going).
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

--- The only child FRAME of a bar's hit frame. QM-066: there must be NONE -- the
--- in-transit cap of QM-060 is gone, and nothing replaced it.
local function childFrameOf(hit)
    for _, kid in ipairs(rawget(hit, "__children") or {}) do
        if rawget(kid, "__kind") == "Frame" then return kid end
    end
end

local function near(a, b)
    return type(a) == "number" and type(b) == "number" and math.abs(a - b) < 1e-6
end

local function win() return _G.FacteurGoldGraph end

-- ---------------------------------------------------------------------- RUN
local function run(files)
    -- =========================================== [1] the accumulator's arithmetic
    do
        local ns = world(files)
        local C = ns.Credits
        check("[1] the credit module is there and the book starts empty",
            type(C) == "table" and C.Total() == 0 and C.Count() == 0,
            ("type=%s total=%s count=%s ns_keys=%s credits_set=%s"):format(
                type(C),
                type(C) == "table" and tostring(select(1, C.Total())) or "-",
                type(C) == "table" and tostring(C.Count()) or "-",
                (function()
                    local k = {}
                    for key in pairs(ns or {}) do k[#k + 1] = key end
                    table.sort(k)
                    return table.concat(k, ",")
                end)(),
                tostring(type(ns) == "table" and ns.Credits ~= nil)))

        local entry = C.Add("Brinwen Stonecursed", "Amelia Bankerson", 145000, T0, 3801)
        check("[1] Add keeps { to, copper, at, base } in one saved entry",
            entry ~= nil and ns.db.credits.amelia == entry and entry.to == "Amelia Bankerson"
            and entry.copper == 145000 and entry.base == 3801,
            entry and tostring(entry.to))
        check("[1] ...and Total answers that copper", C.Total() == 145000, C.Total())

        -- the SAME toon under another spelling is the same accumulator
        C.Add("Brinwen", "Amelia", 5000, T0 + 60, 3801)
        check("[1] 'Amelia' and 'Amelia Bankerson' are one accumulator",
            C.Count() == 1 and C.Total() == 150000 and keysOf(ns.db.credits)[1] == "amelia",
            C.Count() .. "/" .. C.Total())

        -- two different toons are two entries, oldest first
        C.Add("Brinwen", "Nocturne", 7000, T0 + 120, 41100)
        local open = C.Open()
        check("[1] two toons are two entries, oldest first",
            #open == 2 and open[1].to == "Amelia" and open[2].to == "Nocturne",
            #open)

        -- a second send to the same toon keeps the accumulator's OWN start epoch
        check("[1] the accumulator keeps the epoch of its first send (expiry clock)",
            ns.db.credits.amelia.at == T0, ns.db.credits.amelia.at)

        -- a half-written row is not money
        ns.db.credits.junk = { to = "", copper = 9, at = T0 }
        ns.db.credits.junk2 = { to = "Ghost", copper = 0, at = T0 }
        check("[1] a half-written row is not money", C.Total() == 157000 and C.Count() == 2,
            C.Total() .. "/" .. C.Count())

        -- the texts
        check("[1] the money text is the addon's own",
            C.Coin(145000) == "14g 50s", C.Coin(145000))
        check("[1] the age text is short and human",
            C.Age(45) == "45s" and C.Age(7200) == "2.0h" and C.Age(31 * DAY) == "31.0d",
            C.Age(45) .. "/" .. C.Age(7200) .. "/" .. C.Age(31 * DAY))
        -- QM-085: /fac debug must state the BOOK, not just one name -- a module
        -- that loaded but lost a dependency would otherwise read as "no credit".
        local line = C.Line(T0 + 3600)
        check("[1] the debug line states the book: credit: N open",
            line:match("^credit: 2 open %- ") ~= nil, line)
        do
            -- an empty book still names itself, never a blank or an error
            local keep = ns.db.credits
            ns.db.credits = {}
            local said = C.Line(T0)
            ns.db.credits = keep
            check("[1] ...and an empty book says so in words", said == "credit: none", said)
            check("[1] ...with the book restored untouched", C.Count() == 2, C.Count())
        end
        check("[1] a name without a first word has no accumulator key",
            C.Key("") == nil and C.Key(nil) == nil and C.Key("  Amelia  ") == "amelia")
    end

    -- ============================================================ [2] the capture
    do
        local ns = world(files)
        local C = ns.Credits

        -- the client's order: the field is readable on INFO_UPDATE, zeroed by the
        -- Reset before MAIL_SEND_SUCCESS, so the stash is the only witness left
        sendMoney(ns, "Amelia", 145000)
        check("[2] the send is credited from the stashed amount",
            C.Total() == 145000 and C.Count() == 1, C.Total())

        -- a send whose field was still readable in the handler needs no stash
        sendMoney(ns, "Amelia", 5000, { live = true })
        check("[2] a live money field is read too",
            C.Total() == 150000, C.Total())

        -- an item-only letter must not inherit the previous amount
        sendMoney(ns, "Amelia", 7000)
        local before = C.Count()
        boxText = "Amelia"
        field.copper = 0
        fire(ns, "MAIL_SEND_SUCCESS")
        check("[2] the stash is spent by the send that used it (no inherited amount)",
            C.Count() == before and C.Total() == 157000, C.Total())
        check("[2] ...which the debug line counts as a skipped send",
            has(ns.Debug.Build(), "skipped="), C.Line())

        -- a send to yourself is not a transfer: your own purse is read live
        sendMoney(ns, "Brinwen", 9000)
        check("[2] a send to yourself is not credited",
            C.Count() == before and C.info.self == 1, C.info.self)

        -- a gift to somebody else never enters the book
        sendMoney(ns, "Gandalf", 5000, { live = true })
        check("[2] a send to a character we do not track is not credited",
            C.Count() == before and C.info.unknown == 1 and C.info.lastUnknown == "Gandalf",
            C.Count() .. "/" .. tostring(C.info.lastUnknown))
        local dump = ns.Debug.Build()
        check("[2] ...and /fac debug names the recipient it could not account for",
            has(dump, "credit: ") and has(dump, "unknown: Gandalf"),
            (dump:match("credit:[^\n]*") or "no line"))
    end

    -- ====================================================== [3] the account total
    do
        local ns = world(files)
        local C = ns.Credits
        local G = ns.Gold
        local GG = ns.GoldGraph

        purse = 172800
        G.PurseRead(T0)
        local snap = G.Snapshot()
        check("[3] before the send: Brinwen 17g 28s + Amelia 38s 1c + Nocturne 4g 11s",
            snap.total == 217701 and snap.known == 217701 and snap.credit == 0
            and snap.per["Brinwen"] == 172800 and snap.per["Amelia"] == 3801
            and snap.per["Nocturne"] == 41100, tostring(snap.total))
        check("[3] ...and the model reads the same 21g 77s 1c",
            GG.Model("7d", T0).total == 217701 and GG.Model("7d", T0).credit == 0)

        ns.db.goldHistory = {}
        local rowBefore = G.Sample(T0)
        check("[3] a sample before the send carries no credit",
            rowBefore and rowBefore.total == 217701 and rowBefore.credit == 0
            and rowBefore.known == 217701, rowBefore and rowBefore.total)

        -- the send: the purse drops (the client fires PLAYER_MONEY), the mail
        -- leaves, Amelia is not logged in
        purse = 27800
        fire(ns, "PLAYER_MONEY")
        sendMoney(ns, "Amelia", 145000)
        check("[3] the send is credited to Amelia (14g 50s)",
            C.Total() == 145000 and C.Count() == 1, C.Total())

        snap = G.Snapshot()
        check("[3] Brinwen really is down (2g 78s), Amelia still reads 38s 1c",
            snap.per["Brinwen"] == 27800 and snap.per["Amelia"] == 3801,
            tostring(snap.per["Brinwen"]) .. "/" .. tostring(snap.per["Amelia"]))
        check("[3] ...the purses alone read 7g 27s 1c, and the credit is 14g 50s",
            snap.known == 72701 and snap.credit == 145000, snap.known .. "/" .. snap.credit)
        check("[3] ...so the ACCOUNT TOTAL DOES NOT DIP: 21g 77s 1c before and after",
            snap.total == 217701, snap.total)

        local model = GG.Model("7d", T0 + HOUR)
        check("[3] the model total is the account total, not the purses",
            model.total == 217701 and model.known == 72701 and model.credit == 145000,
            model.total .. "/" .. model.known .. "/" .. model.credit)

        local rowAfter = G.Sample(T0 + HOUR + 60)
        check("[3] the sample's total carries the credit, its per still the purses",
            rowAfter and rowAfter.total == 217701 and rowAfter.credit == 145000
            and rowAfter.known == 72701 and rowAfter.per["Brinwen"] == 27800,
            rowAfter and (rowAfter.total .. "/" .. rowAfter.credit))

        -- the chart: same total, same height -- no cliff
        local bars = G.Bucket(ns.db.goldHistory, 30)
        local heights = GG.Heights(bars, GG.PLOT_H, GG.MIN_BAR_H)
        check("[3] the bucket after the send is not a drop (equal total, equal height)",
            #bars == 2 and near(bars[1].total, bars[2].total) and near(heights[1], heights[2]),
            tostring(bars[1] and bars[1].total) .. "/" .. tostring(bars[2] and bars[2].total))

        -- the credited toon's details row owns the credit, so the rows still sum
        -- to the account total
        local rows, total = GG.DetailRows(model)
        local amelia
        for _, r in ipairs(rows) do
            if r.name == "Amelia" then amelia = r end
        end
        check("[3] Amelia's row shows the purse plus the credit (14g 88s 1c)",
            amelia and amelia.copper == 3801 and amelia.credit == 145000
            and amelia.value == 148801, amelia and amelia.value)
        check("[3] ...and the rows sum to the account total",
            total == 217701, total)

        -- on screen: the account line and the title band read the account total
        clock = T0 + HOUR + 60
        ns.Settings:Open()
        ns.Tabs.Select("gold")
        -- QM-114 re-pin: the account line is numbers only (total · characters ·
        -- samples); the provenance sentence moved into its tooltip.
        local _, accountLine = findText(_G.FacteurGoldDetail, "· 2 samples")
        check("[3] the account line is the account total, with no 'incl.' suffix and no prose",
            accountLine == ("21g 77s · %d characters · 2 samples"):format(#rows),
            tostring(accountLine))
        local _, band = textIs(win(), "21g 77s")
        check("[3] ...and the title band agrees with it", band == "21g 77s", tostring(band))
        -- QM-114 re-pin: the credit is a SUFFIX on Amelia's gold number -- the
        -- purse that was read, one space, then `+14g 50s` -- never a column of its
        -- own and never the word "mail" (the tooltip says that).
        local _, provenance = findText(_G.FacteurGoldDetail, "+14g 50s")
        check("[3] ...and Amelia's row carries the credit as a suffix on her gold: '38s 1c +14g 50s'",
            provenance ~= nil
            and provenance:match("^38s 1c |c%x%x%x%x%x%x%x%x%+14g 50s|r$") ~= nil
            and not has(provenance, "mail"), tostring(provenance))
        check("[3] ...and no string on the details block says 'mail'",
            findText(_G.FacteurGoldDetail, "mail") == nil)
        local ameliaTip
        for _, kid in ipairs(rawget(_G.FacteurGoldDetail, "__children") or {}) do
            local tip = rawget(kid, "__tip")
            if type(tip) == "string" and tip:find("^Amelia") then ameliaTip = tip end
        end
        check("[3] ...and her row's tooltip carries the sentence: purse, the mail, the age",
            ameliaTip ~= nil
            and ameliaTip:match("^Amelia — purse 38s 1c, plus 14g 50s in the mail, read %S+ ago$") ~= nil,
            tostring(ameliaTip))

        -- the race this card exists for: PLAYER_MONEY samples the purse BEFORE the
        -- send event is seen, so the row is written with the drop and no credit.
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
            #nsR.db.goldHistory == 2 and raced.total == 72701 and (raced.credit or 0) == 0,
            #nsR.db.goldHistory .. "/" .. tostring(raced and raced.total))
        sendMoney(nsR, "Amelia Bankerson", 145000)
        local fixed = nsR.db.goldHistory[#nsR.db.goldHistory]
        check("[3] ...and the send event repairs that row in place (same stamp, no dip)",
            #nsR.db.goldHistory == 2 and fixed.t == T0 and fixed.total == 217701
            and fixed.credit == 145000 and fixed.known == 72701,
            tostring(fixed and fixed.t) .. "/" .. tostring(fixed and fixed.total))
    end

    -- ============================================================== [4] settle
    do
        local ns, book = world(files)
        local C = ns.Credits
        local G = ns.Gold

        purse = 172800
        G.PurseRead(T0)
        purse = 27800
        G.PurseRead(T0 + MIN)
        sendMoney(ns, "Amelia Bankerson", 145000)
        check("[4] the send is credited", C.Count() == 1 and C.Total() == 145000, C.Total())

        -- the destination still reads her last purse: not evidence
        book.amelia.copper = 3801
        local same = G.Snapshot()
        check("[4] an unchanged destination reading leaves the credit standing",
            C.Count() == 1 and same.total == 217701, C.Count() .. "/" .. same.total)

        -- the SENDER is flush again (a sale, another income): never evidence
        purse = 300000
        local senderRich = G.Snapshot()
        check("[4] the SENDER's purse is never evidence, even when it is flush",
            C.Count() == 1 and senderRich.credit == 145000, C.Count())
        purse = 27800

        -- the destination's purse moved: the REAL reading supersedes the guess
        book.amelia.copper = 150000
        book.amelia.at = clock
        local snap = G.Snapshot()
        check("[4] the destination reading the money moved clears the credit",
            C.Count() == 0 and C.Total() == 0, C.Count())
        check("[4] ...and the total is the purses that were read (21g 89s)",
            snap.total == 218900 and snap.known == 218900 and snap.credit == 0, snap.total)
        check("[4] ...the accumulator is gone from the save",
            ns.db.credits == nil or next(ns.db.credits) == nil)
        check("[4] ...and it is counted for /fac debug",
            C.info.cleared == 1 and C.info.clearedToday == 1, C.info.cleared)

        -- the real path this exists for: the alt logs in. A live purse is the
        -- truth by definition -- it clears whatever it says, even the same
        -- number the stale reading had.
        local ns2, book2 = world(files)
        purse = 172800
        ns2.Gold.PurseRead(T0)
        sendMoney(ns2, "Amelia", 145000)
        purse = 27800
        -- log in as Amelia, whose purse still reads 38s 1c; Brinwen's own ledger
        -- entry was written by her last read (the send had already left her purse)
        book2.brinwen.copper = 27800
        me = "Amelia"
        purse = 3801
        fire(ns2, "PLAYER_LOGIN")       -- the login IS the live read
        local live = ns2.Gold.Snapshot()
        check("[4] logging the destination in clears the credit (a live read is the truth)",
            ns2.Credits.Count() == 0 and live.credit == 0, ns2.Credits.Count())
        check("[4] ...and the total is her live purse plus the other readings",
            live.per["Amelia"] == 3801 and live.total == 27800 + 3801 + 41100, live.total)
        check("[4] a cleared credit is never double counted",
            live.total == live.known, live.total .. "/" .. live.known)
    end

    -- ============================================================== [5] expiry
    do
        local ns, data = world(files)
        local C = ns.Credits
        purse = 27800
        ns.Gold.PurseRead(T0)
        C.Add("Brinwen", "Amelia", 145000, T0, 3801)

        clock = T0 + 29 * DAY
        check("[5] 29 days of mail age is still a credit",
            C.Total() == 145000 and C.Count() == 1 and #chat == 0, C.Total())

        clock = T0 + 31 * DAY
        local snap = ns.Gold.Snapshot()
        check("[5] past the deadline the credit is dropped ONCE",
            C.Count() == 0 and C.Total() == 0 and C.info.expired == 1, C.Count())
        check("[5] ...with one chat line naming the recipient",
            #chat == 1 and has(chat[1], "credit to Amelia expired - was it returned?"),
            #chat > 0 and chat[1] or "no chat")
        check("[5] ...and the total stops carrying it",
            snap.credit == 0 and snap.total == 27800 + 3801 + 41100, snap.total)

        local again = ns.Gold.Snapshot()
        check("[5] ...and it is never reported twice",
            C.info.expired == 1 and #chat == 1 and again.credit == 0, #chat)
    end

    -- ==================================================== [6] strangers, self
    do
        local ns = world(files)
        local C = ns.Credits
        purse = 172800

        sendMoney(ns, "Gandalf", 5000, { live = true })
        check("[6] a stranger is never credited", C.Count() == 0 and C.Total() == 0, C.Count())

        local known = ns.db.known
        if type(known) ~= "table" then known = {}; ns.db.known = known end
        known["Gandalf"] = { seen = T0 }
        sendMoney(ns, "Gandalf", 5000, { live = true })
        check("[6] ...but a toon the account HAS seen is",
            C.Count() == 1 and C.Total() == 5000, C.Total())

        local ns2 = world(files)
        purse = 172800
        sendMoney(ns2, "Brinwen", 5000, { live = true })
        check("[6] a mail to yourself is not a transfer (your own purse is live)",
            ns2.Credits.Count() == 0 and ns2.Credits.info.self == 1,
            ns2.Credits.info.self)
    end

    -- ============================================================== [7] the chart
    do
        local ns, data6 = world(files)
        local GG = ns.GoldGraph
        local G = ns.Gold

        -- the QM-060 cap and its tooltip line are GONE, not hidden
        check("[7] the in-transit cap is not in the file any more",
            GG.DrawCap == nil and GG.TransitText == nil and GG.CAP_MIN_H == nil)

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

        local info = GG.Info()
        check("[7] the last draw saw the credit and drew NO cap",
            info.credit == 145000 and info.caps == nil, tostring(info.credit))
        local bars = shownBars()
        check("[7] the plot draws one bar per hour", #bars == 2, #bars)
        local before, after = bars[1], bars[2]
        check("[7] the bucket after the send is the newest one and carries the credit",
            after and tonumber(after.bar.credit) == 145000
            and (tonumber(before.bar.credit) or 0) == 0,
            tostring(after and after.bar.credit))
        check("[7] ...and NO bar wears a child frame (the cap is gone)",
            childFrameOf(before.hit) == nil and childFrameOf(after.hit) == nil)
        check("[7] ...the stack fills the bar (the credit is inside, not above it)",
            after and near(after.h, (GG.Heights(G.Bucket(ns.db.goldHistory, 30),
                GG.PLOT_H, GG.MIN_BAR_H))[2]))

        -- the three states, and only three: a measured hour (a stack), a carried
        -- hour (the same stack, the skyline repeats), and a dash where the data
        -- layer had nothing. There is no fourth mark for money.
        local series = G.Series("7d", clock + 3 * HOUR)
        local carried = 0
        for _, p in ipairs(series) do if p.carried then carried = carried + 1 end end
        check("[7] the carried hours are still carried, not marked on the bar",
            carried >= 1, carried)
        check("[7] nothing in the page mentions transit or a cap",
            GG.NOTE ~= nil and GG.GAP_NOTE ~= nil
            and not has(GG.NOTE, "transit") and not has(GG.GAP_NOTE, "transit")
            and not has(tostring((_G.FacteurGoldDetail or {}).__last or ""), "transit"))
    end

    -- ============================================================== [8] wiring
    do
        local function srcText(name)
            for _, f in ipairs(type(SRC_TEXT) == "table" and SRC_TEXT or {}) do
                if f.name == name then return f.code end
            end
        end
        local toc = srcText("Facteur.toc") or ""
        local credits = srcText("Logic/Credits.lua")
        local graph = srcText("UI/GoldGraph.lua")
        local _, tocHits = (toc or ""):gsub("Logic\\Credits%.lua", "")
        check("[8] the toc ships Logic/Credits.lua exactly once", tocHits == 1, tocHits)
        check("[8] ...after Logic/Gold.lua, so the sampler can see it",
            (toc or ""):find("Logic\\Gold%.lua") < (toc or ""):find("Logic\\Credits%.lua"), "order")
        check("[8] ...and no longer ships the transfer ledger",
            not has(toc, "Transfers"), toc)
        check("[8] the file creates NO frame of its own (the events ride the gold boot frame)",
            credits ~= nil and not has(credits, "CreateFrame"), "found CreateFrame")
        check("[8] ...and GoldGraph registers the send-page events on that frame",
            has(graph or "", 'RegisterEvent, boot, "MAIL_SEND_SUCCESS"')
            and has(graph or "", 'RegisterEvent, boot, "MAIL_SEND_INFO_UPDATE"')
            and has(graph or "", 'RegisterEvent, boot, "MAIL_SHOW"'), "missing event")
        -- run.js names the file too; a run.js entry for a file that no longer
        -- exists would make every suite fail to load, so the load above IS the
        -- check. The dangling-reference sweep below covers src/.
        -- the card's grep, as a check: no dangling reference anywhere in src/
        local dangling = {}
        for _, f in ipairs(type(SRC_TEXT) == "table" and SRC_TEXT or {}) do
            if has(f.code, "Transfers") or has(f.code, "InTransit") then
                dangling[#dangling + 1] = f.name
            end
        end
        check("[8] nothing in src/ still mentions Transfers or InTransit",
            #dangling == 0, table.concat(dangling, ","))
        check("[8] the module registers itself as ns.Credits",
            has(credits or "", "ns.Credits = C"))
    end

    out(("%d passed, %d failure(s)"):format(passes, failures))
    return failures
end

RUN = run
