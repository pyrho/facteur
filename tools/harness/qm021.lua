-- qm021.lua -- QM-021 evidence: the floor allocates to EVERY short character
-- (each capped at its own shortfall) and beats the player's MAIL override.
-- The player's own dump: bank alt Amelia holds 26 Basic Campfire Kit (a 6-stack
-- and a 20-stack), floor 20, Nocturne short 14, Brinwen short 5, and a manual
-- mail override 279981 -> Nocturne. 0.20.0 mailed all 26 to Nocturne.
-- Run AFTER harness.lua; it replaces RUN, so it runs alone:
--
--   node run.js <addonDir> harness.lua qm021.lua
--
-- Blocks:
--   [1] the EXACT user case: Nocturne 14 (the 6-stack whole + 8 split off the
--       20-stack), Brinwen 5, the other 7 STAY; no row carries 26; the override
--       yields; the minimums line keeps its shape; the verdict lines read 14x/5x.
--   [2] the player's path (Fill mail button): press 1 prepares Nocturne's 14,
--       Send, press 2 prepares Brinwen's 5 (the button's __to advances), then
--       nothing is left to mail.
--   [3] a mail override to a toon that is NOT short still cannot take it; a
--       keep override (not a mail one) is left alone.
--   [4] Syndicator off: nobody could check the floor, so the override stands.
--   [5] a toon that is NOT the bank alt: keeps the floor, its surplus is
--       poured into the short characters (capped), the rest goes to the bank.
--   [6] bank alt, nobody short: everything stays, zero mail rows.
--   [7] bag order must not matter (20-stack first, then the 6-stack).
--   [8] less on the bank than the shortfalls add up to: the first short
--       character takes it all, the second gets no row, nothing is invented.
--       (QM-022 narrowed [8] to "nothing over the floor stays"; the shortage
--       itself is [1] and [10], and since QM-097 the fair split is [13].)
--   [13] QM-097: when the stock cannot fill the floor it is split FAIRLY
--       (water-fill: lowest final holding first, ties -> bigger need -> name),
--       never first-come: 0/0/0 x 30 -> 10/10/10, 18/0/0 x 10 -> 0/5/5, 0/0 x 45
--       -> 20/20 + 5 to the sink, 0/0/0 x 2 -> 1/1/0; the shortfall is named in
--       the mail rows' reason; the same bag always gives the same grants.

unpack = unpack or table.unpack
local DOT = "\194\183"   -- U+00B7, the middle dot the CTA label carries (QM-037)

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

local function countOf(list, pred)
    local n = 0
    for _, v in ipairs(list) do if pred(v) then n = n + 1 end end
    return n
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

local KIT = 279981
local NOCTURNE, BRINWEN, DEMETRIUS = "Nocturne Shadowglide", "Brinwen Stonecursed", "Demetrius Ironvale"
local BANK = "Amelia Bankerson"

--- The whole mutable world: bag slots (bag 0), what every OTHER character
--- holds (bags / mail), and who the player is. `answer` rebuilds Syndicator's
--- reply from it on every call, so a "Send" shows up on the next scan.
local function buildWorld(w, chat)
    local bag = { size = 8, slots = w.slots }
    local function link(id)
        return ("|cff9d9d9d|Hitem:%d::::::::::|h[Basic Campfire Kit]|h|r"):format(id)
    end
    override("GetTime", function() return 1000 end)
    override("InCombatLockdown", function() return false end)
    override("GetCurrentKeyBoardFocus", function() return nil end)
    override("print", function(...)
        local parts = {}
        for i = 1, select("#", ...) do parts[#parts + 1] = tostring((select(i, ...))) end
        chat[#chat + 1] = table.concat(parts, " ")
    end)
    override("UnitName", function() return w.me or "Amelia", nil end)
    override("UnitClass", function() return "Warrior", "WARRIOR" end)
    override("GetInventorySlotInfo", function(name) return 5, name end)
    override("GetInventoryItemLink", function() return nil end)
    override("C_Container", {
        GetContainerNumSlots = function(b) return b == 0 and bag.size or 0 end,
        GetContainerNumFreeSlots = function(b)
            local free = 0
            if b == 0 then
                for s = 1, bag.size do if not bag.slots[s] then free = free + 1 end end
            end
            return free, 0
        end,
        GetContainerItemLink = function(b, s)
            local st = b == 0 and bag.slots[s]
            return st and link(st.id) or nil
        end,
        GetContainerItemInfo = function(b, s)
            local st = b == 0 and bag.slots[s]
            if not st then return nil end
            return { itemID = st.id, stackCount = st.count, quality = 1,
                isLocked = false, hyperlink = link(st.id) }
        end,
        PickupContainerItem = function() return nil end,
    })
    -- Forever's real surface: C_Item only, no bare GetItemInfo.
    override("C_Item.GetItemInfo", function(id)
        if id ~= KIT then return nil end
        return "Basic Campfire Kit", link(id), 1, 1, 1, "Trade Goods", "x", 20, "", "icon", 1, 7, 5, 0, 0, 0, false
    end)
    override("C_Item.GetItemInfoInstant", function(id)
        if id ~= KIT then return nil end
        return id, "x", "x", "", "icon", 7, 5
    end)
    if w.synd == false then return end
    local function person(name, held)
        return { character = name, realmNormalized = "Test", className = "PALADIN",
            race = "Human", sex = 2, bags = held.bags or 0, bank = 0, mail = held.mail or 0,
            equipped = 0, auctions = 0, void = 0 }
    end
    override("Syndicator", { API = {
        GetInventoryInfoByItemID = function()
            local rows = {}
            for name, held in pairs(w.held) do rows[#rows + 1] = person(name, held) end
            return { characters = rows, guilds = {} }
        end,
        GetAllCharacters = function()
            local list = {}
            for name in pairs(w.held) do list[#list + 1] = name .. "-Forever-Test" end
            table.sort(list)
            return list
        end,
        IsReady = function() return true end,
    } })
end

--- The user's world: bank alt Amelia, stacks 6 + 20 of the kit, Nocturne holds
--- 6 (short 14), Brinwen 15 (short 5), Demetrius 30.
local function userWorld(extra)
    local w = { me = "Amelia", slots = {
        [1] = { id = KIT, count = 6 }, [2] = { id = KIT, count = 20 } },
        held = {
            [BANK] = { bags = 26 }, [NOCTURNE] = { bags = 6 },
            [BRINWEN] = { bags = 15 }, [DEMETRIUS] = { bags = 30 } } }
    for k, v in pairs(extra or {}) do w[k] = v end
    return w
end

local function kitRows(rows)
    local list = {}
    for _, r in ipairs(rows) do if r.entry.itemID == KIT then list[#list + 1] = r end end
    return list
end

local function byTo(rows, name)
    for _, r in ipairs(rows) do
        if r.verdict == "mail" and type(r.to) == "string" and r.to:match("^(%S+)") == name:match("^(%S+)") then
            return r
        end
    end
end

local function mailUnits(rows)
    local n = 0
    for _, r in ipairs(rows) do if r.verdict == "mail" then n = n + (tonumber(r.sendCount) or 0) end end
    return n
end

--- Every unit of the item that appears in some row: mail rows carry their share,
--- keep rows the units that stay (a whole stack carries its own count).
local function accounted(rows)
    local n = 0
    for _, r in ipairs(rows) do
        if r.verdict == "mail" then n = n + (tonumber(r.sendCount) or 0)
        else n = n + (tonumber(r.units) or tonumber(r.entry.count) or 0) end
    end
    return n
end

-- ----------------------------------------------------------- window plumbing
local created
local function instrument()
    created = {}
    local base = _G.CreateFrame
    override("CreateFrame", function(kind, name, parent, template)
        local w = base(kind, name, parent, template)
        created[#created + 1] = w
        return w
    end)
end

--- The Fill mail button: the one widget PaintMailButton gave a __count.
local function fillButton()
    for _, w in ipairs(created) do
        if rawget(w, "__count") ~= nil and rawget(w, "label") then return w end
    end
end

-- ------------------------------------------------------------------- cases

local function run(files)
    -- ================================================================== 1
    reset()
    do
        local chat = {}
        local w = userWorld()
        buildWorld(w, chat)
        local ns = loadFresh(files)
        ns.Alts:Set("bank", BANK)
        ns.Judge:SetMinimum(KIT, 20)
        -- The user's manual override, exactly as he has it.
        ns.db.overrides = { [KIT] = { verdict = "mail", to = NOCTURNE } }

        -- Positive control: the roster the minimums line prints.
        local roster = ns.Synd.Short(KIT, 20)
        check("[1] the roster is Nocturne +14 then Brinwen +5",
            roster and #roster == 2 and roster[1].name == NOCTURNE and roster[1].short == 14
            and roster[2].name == BRINWEN and roster[2].short == 5,
            roster and #roster)

        local okV, verdicts = pcall(ns.Judge.Verdicts, ns.Judge)
        check("[1] judging does not throw", okV == true, tostring(verdicts))
        local rows = kitRows(okV and verdicts or {})
        local noc, brin = byTo(rows, "Nocturne"), byTo(rows, "Brinwen")

        check("[1] Nocturne gets the 6 over the floor, not 26",
            noc and noc.sendCount == 6, noc and tostring(noc.sendCount))
        check("[1] Brinwen gets no row: 6 units never reach her (Nocturne is short 14 first)",
            brin == nil, brin and tostring(brin.sendCount))
        check("[1] no row carries more than the 6 surplus",
            countOf(rows, function(r) return (tonumber(r.sendCount) or 0) > 6 end) == 0)
        check("[1] 6 units are mailed, not 26", mailUnits(rows) == 6, mailUnits(rows))
        check("[1] every unit is in exactly one row (6 + 14 stay + 6 sent = 26)",
            accounted(rows) == 26, accounted(rows))
        -- QM-022: the floor means the same thing ON the bank alt -- he keeps his 20.
        local keptUnits, keepRows = 0, 0
        for _, r in ipairs(rows) do
            if r.verdict == "keep" then
                keepRows = keepRows + 1
                keptUnits = keptUnits + (tonumber(r.units) or tonumber(r.entry.count) or 0)
            end
        end
        check("[1] the bank alt keeps its own 20, as two keep rows (the 6 and the 14 that stay)",
            keptUnits == 20 and keepRows == 2, keptUnits .. "/" .. keepRows)
        check("[1] ...and nothing is mailed to the bank alt itself",
            countOf(rows, function(r) return r.verdict == "mail" and r.to == BANK end) == 0)
        check("[1] the override did not win: no row says 'You set this'",
            noc and noc.reason ~= "You set this" and has(noc.reason, "Everyone needs 20"),
            noc and tostring(noc.reason))
        check("[1] the mail row carries the floor value", noc and noc.floor == 20)
        -- QM-097: 6 to give against 14 + 5 needed -- the floor is NOT met, and
        -- the row says so (19 needed, 6 given: 13 short).
        check("[1] QM-097: the half-filled floor says so (13 short of what's needed)",
            noc and noc.reason == "Everyone needs 20 (13 short of what's needed, send 6)",
            noc and tostring(noc.reason))
        check("[1] the mail override is not counted as skipped",
            ns.Judge.SkipCount() == 0, ns.Judge.SkipCount())

        -- The delivery for the first press: 6 split off the 20-stack.
        local to, items = ns.Judge:FirstDeliveryFrom(rows)
        check("[1] the first delivery is Nocturne's", to == NOCTURNE, tostring(to))
        check("[1] ...6 split off the 20-stack, one stack",
            items and #items == 1 and items[1].slot == 2 and items[1].count == 6
            and items[1].stackCount == 20 and items[1].split == true,
            items and #items)

        -- /fac debug: the verdict lines and the (unchanged) minimums line.
        local dump = ns.Debug.Build()
        check("[1] /fac debug: a 'mail 6x' row to Nocturne",
            has(dump, "mail 6x " .. KIT) and has(dump, "-> " .. NOCTURNE), "")
        check("[1] /fac debug: the 20 that stay show as keep 6x and keep 14x",
            has(dump, "keep 6x " .. KIT) and has(dump, "keep 14x " .. KIT), "")
        check("[1] /fac debug: no whole-stack 'mail 20x' / 'mail 26x' / 'mail 14x' row survives",
            not has(dump, "mail 20x") and not has(dump, "mail 26x") and not has(dump, "mail 14x"))
        check("[1] /fac debug: the minimums line keeps its shape",
            has(dump, "Basic Campfire Kit x20: short Nocturne Shadowglide +14, Brinwen Stonecursed +5"),
            (dump:match("minimums   : ([^\n]*)") or "?"))
        ns.Judge:Verdicts()      -- a rescan of the same bags must not repeat the notice
        local told = countOf(chat, function(l) return has(l, "mail override yields to the floor") end)
        check("[1] the override's yielding is said ONCE", told == 1, told)
        check("[1] one fill line names Nocturne",
            countOf(chat, function(l) return has(l, "Fill goes to Nocturne") end) == 1,
            table.concat(chat, " | "))
    end

    -- ================================================================== 2
    -- The PLAYER's path: the Fill mail button, one press, then Send.
    do
        local chat = {}
        local w = userWorld()
        reset()
        buildWorld(w, chat)
        instrument()
        local ns = loadFresh(files)
        ns.Alts:Set("bank", BANK)
        ns.Judge:SetMinimum(KIT, 20)
        ns.db.overrides = { [KIT] = { verdict = "mail", to = NOCTURNE } }
        ns.Main:Toggle()
        OpenEverySection(ns)        -- QM-088: the window opens folded except LOOK

        local btn = fillButton()
        check("[2] the Fill mail button exists (positive control)", btn ~= nil)
        -- What the window DRAWS must agree with Judge.last: the 6 surplus and the
        -- 20 that stay, not the 6- and 20-stacks they were cut from.
        local function drawn(verdict)
            for _, k in ipairs(rawget(_G.FacteurScrollContent, "__children") or {}) do
                if rawget(k, "__shown") and rawget(k, "__entry") ~= nil
                    and rawget(k, "__verdict") == verdict and k.label
                    and has(k.label:GetText(), "Basic Campfire Kit") then
                    return k.label:GetText(), rawget(k, "__to")
                end
            end
        end
        local noc, kept = nil, drawn("keep")
        for _, k in ipairs(rawget(_G.FacteurScrollContent, "__children") or {}) do
            if rawget(k, "__shown") and rawget(k, "__verdict") == "mail" and k.label then
                if rawget(k, "__to") == NOCTURNE then noc = k.label:GetText() end
            end
        end
        check("[2] the window draws Nocturne's row as x6 (the surplus, not the 20 it came from)",
            has(noc, "x6") and not has(noc, "x20") and not has(noc, "x26"), tostring(noc))
        check("[2] ...and the stay-here row groups to x20",
            has(kept, "x20"), tostring(kept))
        check("[2] ...and the summary bar says keep 1 / mail 1 (Nocturne 1)",
            has(ns.Main.LayoutInfo().summary, "keep 1")
            and has(ns.Main.LayoutInfo().summary, "mail 1 (Nocturne Shadowglide 1)"),
            tostring(ns.Main.LayoutInfo().summary))
        check("[2] press 1 is Nocturne's, one stack (the 6 split off the 20)",
            btn and btn.__to == NOCTURNE and btn.__count == 1,
            btn and (tostring(btn.__to) .. "/" .. tostring(btn.__count)))
        check("[2] ...and the label states the pile (count on the button, toon in the note)",
            has(ns.Main.LayoutInfo().mailButton, "FILL " .. DOT)
            and has(ns.Main.LayoutInfo().footNote, "to Nocturne"),
            tostring(ns.Main.LayoutInfo().mailButton) .. " / " .. tostring(ns.Main.LayoutInfo().footNote))

        local sent = {}
        local realFill = ns.Mail.Fill
        ns.Mail.Fill = function(_, delivery) sent[#sent + 1] = delivery; return true end
        ns.Main.FillMail()
        local d1 = sent[1]
        check("[2] press 1 hands Mail:Fill Nocturne's 6, split off the 20-stack",
            d1 and d1.to == NOCTURNE and #d1.items == 1 and d1.items[1].count == 6
            and d1.items[1].stackCount == 20 and d1.items[1].split == true,
            d1 and (tostring(d1.to) .. "/" .. tostring(d1.items and #d1.items)))

        -- The player clicks Send: the 6 leave the bags, Syndicator sees them
        -- arrive in Nocturne's mail (MAIL_SEND_SUCCESS -> MailCache).
        w.slots[2].count = w.slots[2].count - 6
        w.held[NOCTURNE].mail = 6
        ns.Main.Refresh()
        btn = fillButton()
        check("[2] after Send the button has nothing left to fill (the floor's 20 stay)",
            btn and btn.__to == nil and btn.__count == 0,
            btn and (tostring(btn.__to) .. "/" .. tostring(btn.__count)))
        local before = #sent
        ns.Main.FillMail()
        check("[2] ...and a second press sends nothing", #sent == before,
            #sent .. " vs " .. before)
        check("[2] 20 kits stay on the bank alt, never mailed",
            (w.slots[1] and w.slots[1].count or 0) + (w.slots[2] and w.slots[2].count or 0) == 20,
            tostring(w.slots[2] and w.slots[2].count))
        ns.Mail.Fill = realFill
    end

    -- ================================================================== 3
    reset()
    do
        local chat = {}
        local w = userWorld()
        buildWorld(w, chat)
        local ns = loadFresh(files)
        ns.Alts:Set("bank", BANK)
        ns.Judge:SetMinimum(KIT, 20)
        -- The override names a toon that is NOT short: it cannot take the
        -- surplus either (the floor sends where the floor says).
        ns.db.overrides = { [KIT] = { verdict = "mail", to = DEMETRIUS } }
        local rows = kitRows(ns.Judge:Verdicts())
        check("[3] a mail override to a toon that is not short sends it nothing",
            countOf(rows, function(r) return r.verdict == "mail" and r.to == DEMETRIUS end) == 0)
        check("[3] ...the 6 over the floor still go to the short character (Nocturne)",
            byTo(rows, "Nocturne") and byTo(rows, "Nocturne").sendCount == 6,
            byTo(rows, "Nocturne") and byTo(rows, "Nocturne").sendCount)

        -- A KEEP override is the player's call and the floor leaves it alone.
        reset()
        buildWorld(userWorld(), {})
        ns = loadFresh(files)
        ns.Alts:Set("bank", BANK)
        ns.Judge:SetMinimum(KIT, 20)
        ns.db.overrides = { [KIT] = { verdict = "keep" } }
        rows = kitRows(ns.Judge:Verdicts())
        check("[3] a KEEP override still stands: no mail row at all",
            #rows == 2 and countOf(rows, function(r) return r.verdict == "mail" end) == 0
            and rows[1].reason == "You set this", #rows)
        check("[3] ...and it is counted as skipped, once per row",
            ns.Judge.SkipCount() == 2, ns.Judge.SkipCount())
    end

    -- ================================================================== 4
    reset()
    do
        local chat = {}
        local w = userWorld({ synd = false })
        buildWorld(w, chat)
        local ns = loadFresh(files)
        ns.Alts:Set("bank", BANK)
        ns.Judge:SetMinimum(KIT, 20)
        ns.db.overrides = { [KIT] = { verdict = "mail", to = NOCTURNE } }
        local rows = kitRows(ns.Judge:Verdicts())
        check("[4] Syndicator off: the player's mail override stands (floor not checked)",
            #rows == 2 and rows[1].verdict == "mail" and rows[1].to == NOCTURNE
            and rows[2].verdict == "mail" and rows[2].to == NOCTURNE, #rows)
        check("[4] ...and the row says why",
            has(rows[1].floorHint, "your mail override stands"), tostring(rows[1].floorHint))
    end

    -- ================================================================== 5
    -- A toon that is NOT the bank alt, no override: Demetrius holds 45.
    reset()
    do
        local chat = {}
        local w = userWorld({ me = "Demetrius",
            slots = { [1] = { id = KIT, count = 20 }, [2] = { id = KIT, count = 25 } },
            held = { [BANK] = { bags = 50 }, [NOCTURNE] = { bags = 6 },
                [BRINWEN] = { bags = 15 }, [DEMETRIUS] = { bags = 45 } } })
        buildWorld(w, chat)
        local ns = loadFresh(files)
        ns.Alts:Set("bank", BANK)
        ns.Judge:SetMinimum(KIT, 20)
        local rows = kitRows(ns.Judge:Verdicts())
        local noc, brin = byTo(rows, "Nocturne"), byTo(rows, "Brinwen")
        local bank = byTo(rows, "Amelia")
        check("[5] a non-bank toon keeps its floor: the first stack stays whole",
            rows[1] and rows[1].verdict == "keep" and rows[1].reason == "Everyone needs 20",
            rows[1] and tostring(rows[1].reason))
        check("[5] the 25 surplus goes Nocturne 14, Brinwen 5, bank 6",
            noc and noc.sendCount == 14 and brin and brin.sendCount == 5
            and bank and bank.sendCount == 6,
            (noc and noc.sendCount or "-") .. "/" .. (brin and brin.sendCount or "-")
            .. "/" .. (bank and bank.sendCount or "-"))
        check("[5] only the bank row says why it is the bank",
            bank and bank.floorHint == "everyone has 20 - surplus to the bank"
            and noc.floorHint == nil and brin.floorHint == nil, bank and tostring(bank.floorHint))
        check("[5] all 45 units are accounted for", accounted(rows) == 45, accounted(rows))
        -- QM-097: 25 to give against 14 + 5 needed -- the floor IS met, so no
        -- row may claim a shortfall.
        check("[5] QM-097: the stock covers the demand, so no row says 'short of what's needed'",
            countOf(rows, function(r) return has(r.reason, "short of what's needed") end) == 0
            and noc and noc.reason == "Everyone needs 20 (send 14)",
            noc and tostring(noc.reason))
        check("[5] the bank row is the whole 25-stack's leftovers (one stack, 6 split)",
            bank and bank.parts and #bank.parts == 1 and bank.parts[1].count == 6)
        check("[5] Nocturne's 14 came out of the 25-stack too (whole stack is surplus)",
            noc and noc.parts and #noc.parts == 1 and noc.parts[1].count == 14)
    end

    -- ================================================================== 6
    reset()
    do
        local chat = {}
        local w = userWorld({ held = { [BANK] = { bags = 26 }, [NOCTURNE] = { bags = 30 },
            [BRINWEN] = { bags = 30 }, [DEMETRIUS] = { bags = 30 } } })
        buildWorld(w, chat)
        local ns = loadFresh(files)
        ns.Alts:Set("bank", BANK)
        ns.Judge:SetMinimum(KIT, 20)
        local rows = kitRows(ns.Judge:Verdicts())
        check("[6] bank alt, nobody short: two keep rows, zero mail",
            #rows == 2 and mailUnits(rows) == 0 and rows[1].verdict == "keep"
            and rows[2].verdict == "keep", #rows)
        -- QM-022: the floor still holds on the bank alt (20 stay); the 6 over it
        -- has nowhere to go and stays too, and the row says so.
        check("[6] ...the floor's 20 stay, and the 6 nobody needs stays with them",
            accounted(rows) == 26, accounted(rows))
        check("[6] ...with the reason naming what happened, not 'bank alt'",
            rows[1].reason == "Everyone needs 20"
            and has(rows[2].reason, "(stays here)"),
            tostring(rows[1].reason) .. " | " .. tostring(rows[2].reason))
        check("[6] ...and no fill line", countOf(chat, function(l) return has(l, "Fill goes to") end) == 0)
    end

    -- ================================================================== 7
    reset()
    do
        local chat = {}
        local w = userWorld({ slots = { [1] = { id = KIT, count = 20 }, [2] = { id = KIT, count = 6 } } })
        buildWorld(w, chat)
        local ns = loadFresh(files)
        ns.Alts:Set("bank", BANK)
        ns.Judge:SetMinimum(KIT, 20)
        local rows = kitRows(ns.Judge:Verdicts())
        local noc, brin = byTo(rows, "Nocturne"), byTo(rows, "Brinwen")
        check("[7] 20-stack first: the floor keeps it whole (no split)",
            rows[1] and rows[1].verdict == "keep" and rows[1].entry.count == 20
            and rows[1].units == nil and rows[1].keepCount == nil,
            rows[1] and tostring(rows[1].verdict))
        check("[7] ...the 6-stack is the whole surplus and goes out WHOLE to Nocturne",
            noc and noc.sendCount == 6 and #noc.parts == 1 and noc.parts[1].count == 6
            and noc.parts[1].entry.count == 6,
            noc and tostring(noc.sendCount))
        check("[7] ...and Brinwen gets nothing (the 6 are gone before her shortfall)",
            brin == nil)
        check("[7] ...every unit is accounted for", accounted(rows) == 26, accounted(rows))
    end

    -- ================================================================== 8
    -- QM-022: under the floor, nothing is over it -- on the bank alt too, where
    -- 0.20.0 mailed everything. 10 kits with a floor of 20 all stay; so does a
    -- stack that sits exactly on the floor.
    reset()
    do
        local chat = {}
        local w = userWorld({ slots = { [1] = { id = KIT, count = 10 } },
            held = { [BANK] = { bags = 10 }, [NOCTURNE] = { bags = 6 }, [BRINWEN] = { bags = 15 } } })
        buildWorld(w, chat)
        local ns = loadFresh(files)
        ns.Alts:Set("bank", BANK)
        ns.Judge:SetMinimum(KIT, 20)
        local rows = kitRows(ns.Judge:Verdicts())
        check("[8] 10 kits under a floor of 20 all stay on the bank alt",
            #rows == 1 and rows[1].verdict == "keep" and mailUnits(rows) == 0
            and accounted(rows) == 10, #rows .. "/" .. mailUnits(rows))
        check("[8] ...with the floor's reason, no hint of a send",
            rows[1].reason == "Everyone needs 20" and rows[1].floorHint == nil,
            rows[1] and tostring(rows[1].reason))

        -- Exactly on the floor: nothing is surplus, nothing is mailed.
        reset()
        local chat2 = {}
        local w2 = userWorld({ slots = { [1] = { id = KIT, count = 20 } },
            held = { [BANK] = { bags = 20 }, [NOCTURNE] = { bags = 6 }, [BRINWEN] = { bags = 15 } } })
        buildWorld(w2, chat2)
        ns = loadFresh(files)
        ns.Alts:Set("bank", BANK)
        ns.Judge:SetMinimum(KIT, 20)
        rows = kitRows(ns.Judge:Verdicts())
        check("[8] a stack exactly on the floor: one keep row, no mail",
            #rows == 1 and rows[1].verdict == "keep" and mailUnits(rows) == 0,
            #rows .. "/" .. mailUnits(rows))
        check("[8] ...and no fill line", countOf(chat2, function(l) return has(l, "Fill goes to") end) == 0)
    end

    -- ================================================================== 9
    -- One 20-stack, floor 12: the surplus is 8, and Nocturne is short 5 while
    -- Brinwen is short 3. Each recipient is ONE split of the same stack, so the
    -- two piles tie on stack count; the press goes to whoever the floor served
    -- FIRST (Nocturne, the bigger shortfall), not to whoever sorts first by name.
    reset()
    do
        local chat = {}
        local w = userWorld({ me = "Demetrius", slots = { [1] = { id = KIT, count = 20 } },
            held = { [BANK] = { bags = 100 }, [NOCTURNE] = { bags = 7 },
                [BRINWEN] = { bags = 9 }, [DEMETRIUS] = { bags = 20 } } })
        buildWorld(w, chat)
        instrument()
        local ns = loadFresh(files)
        ns.Alts:Set("bank", BANK)
        ns.Judge:SetMinimum(KIT, 12)
        local roster = ns.Synd.Short(KIT, 12)
        check("[9] positive control: Nocturne +5 then Brinwen +3",
            roster and #roster == 2 and roster[1].name == NOCTURNE and roster[1].short == 5
            and roster[2].name == BRINWEN and roster[2].short == 3,
            roster and #roster)
        ns.Main:Toggle()
        OpenEverySection(ns)        -- QM-088: the window opens folded except LOOK
        local btn = fillButton()
        check("[9] equal piles (one split each): press 1 is Nocturne's, not Brinwen's (A before N)",
            btn and btn.__to == NOCTURNE and btn.__count == 1,
            btn and (tostring(btn.__to) .. "/" .. tostring(btn.__count)))
    end

    -- ================================================================== 10
    -- The bank alt is the fallback SINK, never a competing recipient: with 10
    -- surplus, a bank that holds 0 (short 20, the biggest) must not eat what
    -- Nocturne (short 14) is owed.
    reset()
    do
        local chat = {}
        local w = userWorld({ me = "Demetrius",
            slots = { [1] = { id = KIT, count = 30 } },
            held = { [BANK] = { bags = 0 }, [NOCTURNE] = { bags = 6 },
                [DEMETRIUS] = { bags = 30 } } })
        buildWorld(w, chat)
        local ns = loadFresh(files)
        ns.Alts:Set("bank", BANK)
        ns.Judge:SetMinimum(KIT, 20)
        local roster = ns.Synd.Short(KIT, 20)
        -- QM-096: the bank alt holds 0 here, so on paper he is the BIGGEST
        -- shortfall -- and he is still not a recipient. Short drops him; the
        -- bank is the sink for whatever nobody claims.
        check("[10] positive control: the bank alt holds 0 yet is not on the roster",
            roster and #roster == 1 and roster[1].name == NOCTURNE and roster[1].short == 14,
            roster and #roster)
        check("[10] ...the roster did see his record (held 0), it is the policy that skips him",
            ns.Synd.Held(BANK, KIT) == 0, tostring(ns.Synd.Held(BANK, KIT)))
        local rows = kitRows(ns.Judge:Verdicts())
        local noc = byTo(rows, "Nocturne")
        check("[10] the 10 surplus go to Nocturne (short 14), not to the bank first",
            noc and noc.sendCount == 10 and byTo(rows, "Amelia") == nil,
            noc and tostring(noc.sendCount))
        -- QM-097: 10 to give against 14 needed: the floor stays 4 short, said out loud.
        check("[10] QM-097: ...and the row says the floor stays 4 short",
            noc and noc.reason == "Everyone needs 20 (4 short of what's needed, send 10)",
            noc and tostring(noc.reason))
    end

    -- ================================================================== 11
    -- QM-022: a pile made of several bag stacks. 6 + 6 + 2 on a normal toon,
    -- floor 6: the first 6-stack keeps the floor, the 2-stack and the other
    -- 6-stack are surplus, and the 2-stack goes out WHOLE first (fewest splits).
    -- Nocturne is short 4, so she takes it in TWO parts; the remainder falls to
    -- the bank alt. Pins the Fill pile count (stacks, not rows) and the
    -- smallest-stack-first order.
    reset()
    do
        local chat = {}
        local w = userWorld({ me = "Demetrius",
            slots = { [1] = { id = KIT, count = 6 }, [2] = { id = KIT, count = 6 },
                [3] = { id = KIT, count = 2 } },
            held = { [BANK] = { bags = 100 }, [NOCTURNE] = { bags = 2 },
                [BRINWEN] = { bags = 20 }, [DEMETRIUS] = { bags = 14 } } })
        buildWorld(w, chat)
        instrument()
        local ns = loadFresh(files)
        ns.Alts:Set("bank", BANK)
        ns.Judge:SetMinimum(KIT, 6)
        local roster = ns.Synd.Short(KIT, 6)
        check("[11] positive control: Nocturne is short 4 alone",
            roster and #roster == 1 and roster[1].name == NOCTURNE and roster[1].short == 4,
            roster and #roster)
        local rows = kitRows(ns.Judge:Verdicts())
        local noc, bank = byTo(rows, "Nocturne"), byTo(rows, "Amelia")
        check("[11] the 2-stack goes out whole first, then 2 split off the 6-stack",
            noc and noc.sendCount == 4 and noc.parts and #noc.parts == 2
            and noc.parts[1].entry.count == 2 and noc.parts[1].count == 2
            and noc.parts[2].entry.count == 6 and noc.parts[2].count == 2,
            noc and noc.parts and #noc.parts)
        check("[11] the rest of the surplus falls to the bank alt",
            bank and bank.sendCount == 4, bank and tostring(bank.sendCount))
        check("[11] every unit is accounted for", accounted(rows) == 14, accounted(rows))
        ns.Main:Toggle()
        OpenEverySection(ns)        -- QM-088: the window opens folded except LOOK
        local btn = fillButton()
        check("[11] the Fill pile counts STACKS: Nocturne's two parts are two attachments",
            btn and btn.__to == NOCTURNE and btn.__count == 2,
            btn and (tostring(btn.__to) .. "/" .. tostring(btn.__count)))
    end

    -- ================================================================== 12
    -- QM-096: the player's report -- "'Everyone needs' should not include the
    -- Bank Alt." He is the SINK for unclaimed surplus, never somebody who needs
    -- stock; the toon you are on keeps its floor locally and is no recipient
    -- either. One fixture, three surfaces (row hint, /fac debug, allocation).
    reset()
    do
        local chat = {}
        local w = userWorld({ me = DEMETRIUS,
            slots = { [1] = { id = KIT, count = 30 } },
            held = { [BANK] = { bags = 0 }, [BRINWEN] = { bags = 15 },
                [NOCTURNE] = { bags = 20 }, [DEMETRIUS] = { bags = 0 } } })
        buildWorld(w, chat)
        local ns = loadFresh(files)
        ns.Alts:Set("bank", BANK)
        ns.Judge:SetMinimum(KIT, 20)

        local roster = ns.Synd.Short(KIT, 20)
        check("[12] QM-096: the roster is the short toon alone",
            roster and #roster == 1 and roster[1].name == BRINWEN and roster[1].short == 5,
            roster and #roster)
        local function listed(name)
            for _, e in ipairs(roster or {}) do
                if e.name == name then return true end
            end
            return false
        end
        check("[12] ...the bank alt holds 0 and is still not listed", not listed(BANK))
        check("[12] ...the toon you are on is not listed either", not listed(DEMETRIUS))
        check("[12] ...and a toon holding exactly the floor stays absent", not listed(NOCTURNE))

        check("[12] the row hint cannot disagree with the roster",
            ns.Main.FloorHint(KIT) == "everyone needs 20 " .. DOT .. " short: Brinwen",
            tostring(ns.Main.FloorHint(KIT)))
        local dump = ns.Debug.Build()
        local minLine = dump:match("minimums   : ([^\n]*)") or "?"
        check("[12] /fac debug's minimums line names the same single toon",
            has(minLine, "Basic Campfire Kit x20: short Brinwen Stonecursed +5"), minLine)
        check("[12] ...with neither the bank alt nor you in it",
            not has(minLine, "Amelia") and not has(minLine, "Demetrius"), minLine)

        -- Acceptance 2: the allocation is what it was at HEAD -- the short toon
        -- still gets her units and the unclaimed surplus still lands on the bank
        -- alt, who is the sink and never a recipient.
        local rows = kitRows(ns.Judge:Verdicts())
        local brin, bank, noc = byTo(rows, "Brinwen"), byTo(rows, "Amelia"), byTo(rows, "Nocturne")
        check("[12] the short toon still receives her units", brin and brin.sendCount == 5,
            brin and tostring(brin.sendCount))
        check("[12] the unclaimed surplus still lands on the bank alt (the SINK)",
            bank and bank.sendCount == 5
            and bank.floorHint == "everyone has 20 - surplus to the bank",
            bank and (tostring(bank.sendCount) .. "/" .. tostring(bank.floorHint)))
        check("[12] nobody mails the surplus as a second short recipient", noc == nil)
        check("[12] nothing is addressed to the toon you are on", byTo(rows, "Demetrius") == nil)
        check("[12] all 30 units are accounted for", accounted(rows) == 30, accounted(rows))
        check("[12] QM-097: 10 to give against 5 needed -- no shortfall is claimed",
            brin and brin.reason == "Everyone needs 20 (send 5)"
            and countOf(rows, function(r) return has(r.reason, "short of what's needed") end) == 0,
            brin and tostring(brin.reason))

        -- Acceptance 4: the exclusion is conditional. With no bank alt set the
        -- same fixture names Amelia again (and still not you).
        ns.Alts:Set("bank", nil)
        local raw = ns.Synd.Short(KIT, 20)
        check("[12] no bank alt: the same fixture names Amelia again",
            raw and #raw == 2 and raw[1].name == BANK and raw[1].short == 20
            and raw[2].name == BRINWEN and raw[2].short == 5,
            raw and #raw)
        local stillMine = false
        for _, e in ipairs(raw or {}) do if e.name == DEMETRIUS then stillMine = true end end
        check("[12] ...and the toon you are on is still skipped", not stillMine)
        check("[12] ...the hint names two short toons",
            ns.Main.FloorHint(KIT) == "everyone needs 20 " .. DOT .. " short: Amelia, Brinwen",
            tostring(ns.Main.FloorHint(KIT)))
        ns.Alts:Set("bank", BANK)
    end

    -- ================================================================== 13
    -- QM-097: the stock cannot fill the floor -> split it FAIRLY, not first-come.
    -- Water-fill: the next unit goes to the recipient whose FINAL holding
    -- (held + granted) is lowest; a tie goes to the bigger need, then the name;
    -- nobody takes more than its own need. When the stock DOES cover every
    -- shortfall nothing changes (the order and the sink are QM-021/022's).
    -- The player's toon is Demetrius (floor 20, kit), the bank alt is the sink;
    -- the three short toons sort A < B < N by name and all share one need (20)
    -- unless a case says otherwise. Every expectation below is hand-computed.
    local ALDOUS = "Aldous Quillfeather"
    local FULL = { Aldous = ALDOUS, Brinwen = BRINWEN, Nocturne = NOCTURNE }

    --- Demetrius holds `stacks` (bag order), the toons in `heldBy` hold what it
    --- says (a toon not named has no record at all), the bank alt holds 100.
    local function floorCase(floor, stacks, heldBy)
        reset()
        local slots, total = {}, 0
        for i, count in ipairs(stacks) do
            slots[i] = { id = KIT, count = count }
            total = total + count
        end
        local held = { [BANK] = { bags = 100 }, [DEMETRIUS] = { bags = total } }
        for name, units in pairs(heldBy) do held[FULL[name]] = { bags = units } end
        buildWorld(userWorld({ me = "Demetrius", slots = slots, held = held }), {})
        local ns = loadFresh(files)
        ns.Alts:Set("bank", BANK)
        ns.Judge:SetMinimum(KIT, floor)
        return kitRows(ns.Judge:Verdicts()), ns
    end

    --- first word of the recipient -> units mailed to it (every mail row).
    local function grantsOf(rows)
        local g = {}
        for _, r in ipairs(rows) do
            if r.verdict == "mail" and type(r.to) == "string" then
                local who = r.to:match("^(%S+)")
                g[who] = (g[who] or 0) + (tonumber(r.sendCount) or 0)
            end
        end
        return g
    end

    --- "10/10/10": the grants of the named recipients, in the order given.
    local function shown(g, names)
        local parts = {}
        for _, n in ipairs(names) do parts[#parts + 1] = tostring(g[n] or 0) end
        return table.concat(parts, "/")
    end

    --- The rows' mail lines in row order, "to:units" -- the whole plan as text.
    local function plan(rows)
        local parts = {}
        for _, r in ipairs(rows) do
            if r.verdict == "mail" then
                parts[#parts + 1] = tostring(r.to):match("^(%S+)") .. ":" .. tostring(r.sendCount)
            end
        end
        return table.concat(parts, ",")
    end

    --- No recipient may be handed more than floor - held (its own need).
    local function overNeed(g, floor, heldBy)
        local bad = {}
        for name, units in pairs(g) do
            if heldBy[name] ~= nil and units > floor - heldBy[name] then
                bad[#bad + 1] = ("%s got %d of a need of %d"):format(name, units, floor - heldBy[name])
            end
        end
        table.sort(bad)
        return #bad == 0, table.concat(bad, "; ")
    end

    local ABN = { "Aldous", "Brinwen", "Nocturne" }
    local function sentence(n) return ("%d short of what's needed"):format(n) end

    -- (a) 0/0/0 holding, 30 to give: 10/10/10. The greedy loop gave 20/10/0.
    do
        local heldBy = { Aldous = 0, Brinwen = 0, Nocturne = 0 }
        local rows = floorCase(20, { 20, 20, 10 }, heldBy)
        local g = grantsOf(rows)
        check("[13] 0/0/0 holding, floor 20, 30 to give: 10/10/10 (not 20/10/0)",
            shown(g, ABN) == "10/10/10", shown(g, ABN))
        local capped, why = overNeed(g, 20, heldBy)
        check("[13] ...no recipient takes more than its own need", capped, why)
        check("[13] ...all 50 units are accounted for, none invented",
            accounted(rows) == 50, accounted(rows))
        check("[13] ...nothing goes to the bank alt (the 30 are all claimed)",
            g.Amelia == nil, tostring(g.Amelia))
        local reasons = {}
        for _, r in ipairs(rows) do
            if r.verdict == "mail" then reasons[#reasons + 1] = r.reason end
        end
        check("[13] ...each mail row says the floor is NOT met: 30 short of what's needed",
            #reasons == 3 and reasons[1] == "Everyone needs 20 (" .. sentence(30) .. ", send 10)"
            and reasons[2] == reasons[1] and reasons[3] == reasons[1], table.concat(reasons, " | "))
        check("[13] ...while the units that stay carry the plain floor reason",
            rows[1].verdict == "keep" and rows[1].reason == "Everyone needs 20",
            tostring(rows[1].reason))
    end

    -- (b) 18/0/0 holding, 10 to give: 0/5/5. The 18-holder (need 2) never gets any.
    do
        local heldBy = { Aldous = 18, Brinwen = 0, Nocturne = 0 }
        local rows = floorCase(20, { 20, 10 }, heldBy)
        local g = grantsOf(rows)
        check("[13] 18/0/0 holding, 10 to give: 0/5/5 (the 18-holder gets none)",
            shown(g, ABN) == "0/5/5", shown(g, ABN))
        local capped, why = overNeed(g, 20, heldBy)
        check("[13] ...no recipient takes more than its own need (18/0/0)", capped, why)
        local brin = byTo(rows, "Brinwen")
        check("[13] ...the reason names the gap: 32 short (2 + 20 + 20 needed, 10 given)",
            brin and brin.reason == "Everyone needs 20 (" .. sentence(32) .. ", send 5)",
            brin and tostring(brin.reason))
    end

    -- (c) 0/0 holding, 45 to give: 20/20, the 5 left over go to the sink. Stock
    -- covers the demand, so this is the OLD path: no shortage sentence anywhere.
    do
        local heldBy = { Aldous = 0, Brinwen = 0 }
        local rows = floorCase(20, { 20, 25, 20 }, heldBy)
        local g = grantsOf(rows)
        check("[13] 0/0 holding, 45 to give: 20/20 and 5 left over for the bank alt",
            shown(g, { "Aldous", "Brinwen", "Amelia" }) == "20/20/5",
            shown(g, { "Aldous", "Brinwen", "Amelia" }))
        local capped, why = overNeed(g, 20, heldBy)
        check("[13] ...no recipient takes more than its own need (0/0)", capped, why)
        local bank = byTo(rows, "Amelia")
        check("[13] ...the leftover keeps QM-022's sink hint (the bank alt)",
            bank and bank.floorHint == "everyone has 20 - surplus to the bank",
            bank and tostring(bank.floorHint))
        check("[13] ...all 65 units are accounted for", accounted(rows) == 65, accounted(rows))
        local told = 0
        for _, r in ipairs(rows) do
            if has(r.reason, "short of what's needed") then told = told + 1 end
        end
        check("[13] ...and when the stock covers the demand NO row claims a shortfall",
            told == 0, told)
        local aldous = byTo(rows, "Aldous")
        check("[13] ...the reasons are the old ones",
            aldous and aldous.reason == "Everyone needs 20 (send 20)",
            aldous and tostring(aldous.reason))
    end

    -- (d) 0/0/0 holding, only 2 to give: 1/1/0. All three tie on everything, so
    -- the NAME decides, and the same bag always gives the same answer.
    do
        local heldBy = { Aldous = 0, Brinwen = 0, Nocturne = 0 }
        local rows = floorCase(20, { 20, 2 }, heldBy)
        local g = grantsOf(rows)
        check("[13] 0/0/0 holding, 2 to give: 1/1/0 (the tie goes to the name)",
            shown(g, ABN) == "1/1/0", shown(g, ABN))
        local capped, why = overNeed(g, 20, heldBy)
        check("[13] ...no recipient takes more than its own need (2 to give)", capped, why)
        check("[13] ...the last toon in the alphabet gets no row at all",
            byTo(rows, "Nocturne") == nil)
        local aldous = byTo(rows, "Aldous")
        check("[13] ...and the reason says 58 short",
            aldous and aldous.reason == "Everyone needs 20 (" .. sentence(58) .. ", send 1)",
            aldous and tostring(aldous.reason))
    end

    -- (e) a TIE with unequal needs: Aldous holds 10 (needs 10), Brinwen holds 0
    -- (needs 20), 11 to give. Brinwen climbs 0 -> 10 alone, then both sit on 10:
    -- the 11th goes to the BIGGER need (Brinwen), not to the earlier name (Aldous).
    do
        local heldBy = { Aldous = 10, Brinwen = 0 }
        local rows = floorCase(20, { 20, 11 }, heldBy)
        local g = grantsOf(rows)
        check("[13] 10/0 holding, 11 to give: 0/11 (the tie goes to the bigger need, not the name)",
            shown(g, { "Aldous", "Brinwen" }) == "0/11", shown(g, { "Aldous", "Brinwen" }))
        local capped, why = overNeed(g, 20, heldBy)
        check("[13] ...no recipient takes more than its own need (10/0)", capped, why)
        local brin = byTo(rows, "Brinwen")
        check("[13] ...the reason says 19 short (10 + 20 needed, 11 given)",
            brin and brin.reason == "Everyone needs 20 (" .. sentence(19) .. ", send 11)",
            brin and tostring(brin.reason))
    end

    -- (f) determinism: the same bag twice gives the same plan; the bag ORDER of
    -- the stacks may change how the units are packed, never WHO gets WHAT.
    do
        local heldBy = { Aldous = 0, Brinwen = 0, Nocturne = 0 }
        local first = plan((floorCase(20, { 20, 20, 10 }, heldBy)))
        local again = plan((floorCase(20, { 20, 20, 10 }, heldBy)))
        check("[13] the same bag twice gives the same plan", first == again, first .. " vs " .. again)
        local same, seen = true, {}
        for _, order in ipairs({ { 10, 20, 20 }, { 20, 10, 20 } }) do
            local g = grantsOf((floorCase(20, order, heldBy)))
            seen[#seen + 1] = shown(g, ABN)
            if shown(g, ABN) ~= "10/10/10" then same = false end
        end
        check("[13] stacks 10/20/20 and 20/10/20: still 10/10/10 (bag order moves the packing only)",
            same, table.concat(seen, " | "))
        local tiny = {}
        for _, order in ipairs({ { 2, 20 }, { 20, 2 } }) do
            tiny[#tiny + 1] = shown(grantsOf((floorCase(20, order, heldBy))), ABN)
        end
        check("[13] stacks 2/20 and 20/2 with 2 to give: both 1/1/0",
            tiny[1] == "1/1/0" and tiny[2] == "1/1/0", table.concat(tiny, " | "))
        local fair = {}
        local heldFair = { Aldous = 18, Brinwen = 0, Nocturne = 0 }
        for _, order in ipairs({ { 10, 20 }, { 20, 10 } }) do
            fair[#fair + 1] = shown(grantsOf((floorCase(20, order, heldFair))), ABN)
        end
        check("[13] stacks 10/20 and 20/10 with 18/0/0 holding: both 0/5/5",
            fair[1] == "0/5/5" and fair[2] == "0/5/5", table.concat(fair, " | "))
    end

    out(("\n%d passed, %d failed"):format(passes, failures))
    if failures > 0 then error("qm021 failures: " .. failures) end
end

_G.RUN = run
