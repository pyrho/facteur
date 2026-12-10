-- rules.lua -- QM-201: the "one number, one owner" resolver.
--
-- Run after harness.lua (it uses that strict widget/API stub and the ONE load
-- funnel):
--
--   node run.js <addonDir> harness.lua rules.lua
--
-- Core/Rules.lua is PURE: no frame, no event, no timer, no client call, no
-- ns.db read or write. So this suite loads it with Core/Core.lua and NOTHING
-- else -- a module that needed the UI to answer would fail here -- and one
-- block loads it into a bare `ns` to prove it writes no global.
--
-- The order of blocks mirrors the model's four lines: [1] the file is pure and
-- shipped, [2] have/want (the field case and the floor's boundary), [3] route
-- (veto vs automatic), [4] the bank alt, [5] the hard gates, [6] the QM-100
-- ledger x QM-194 floor, [7] the invariants no state may break.
--
-- Lines [10] in the field-case block are the QM-200 regression: the player's
-- `keep` override must not eat the floor's surplus mail.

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

-- The item the card's fixture uses. Any id would do: the module only uses it as
-- the floor's key and as the echo in the answer.
local ITEM = 8544

-- ---------------------------------------------------------------- fixtures
-- The namespace the resolver is loaded into (Core + Rules only). Declared
-- before the helpers so `solve` closes over THIS local, not a global.
local NS

--- Build the caller's `state`. Only the fields a block cares about are set, so
--- a block cannot pass by inheriting another block's fixture.
local function make(opts)
    opts = opts or {}
    local bank
    if not opts.noBank then bank = opts.bank or "Amelia Bankerson" end
    local s = {
        toon = opts.toon or "Brinwen",
        bank = bank,
        held = {
            -- `bags` is the only number a decision may use; the other two are
            -- carried so a block can prove they are never summed in.
            bags = opts.bags or 0,
            bank = opts.atBank or 0,
            mail = opts.inMail or 0,
        },
        floors = {},
        override = { verdict = opts.override, to = opts.overrideTo },
        facts = {
            verdict = opts.auto,
            bound = opts.bound or false,
            quest = opts.quest or false,
            equipSet = opts.equipSet or nil,
            conjured = opts.conjured or false,
        },
        sentBy = opts.sentBy,
        demand = opts.demand or {},
    }
    if opts.floor ~= nil then s.floors[ITEM] = opts.floor end
    return s
end

local function solve(opts)
    return NS.Rules.Resolve(make(opts), ITEM)
end

--- The answer as one line, for a FAIL's detail.
local function show(r)
    if type(r) ~= "table" then return tostring(r) end
    return ("route=%s qty=%s to=%s want=%s have=%s why=%s")
        :format(tostring(r.route), tostring(r.qty), tostring(r.to),
            tostring(r.want), tostring(r.have), tostring(r.why))
end

--- Source text with comments removed: a check about CODE must not fail on a
--- comment that names the retired store (the header documents keepCounts).
local function codeOf(text)
    local kept = {}
    for line in (text .. "\n"):gmatch("([^\n]*)\n") do
        kept[#kept + 1] = (line:gsub("%-%-.*$", ""))
    end
    return table.concat(kept, "\n")
end

local function loadOnly(files, wanted)
    local set = {}
    for _, n in ipairs(wanted) do set[n] = true end
    local ns = {}
    for _, f in ipairs(files) do
        if set[f.name] then LoadFile(f, ns) end
    end
    return ns
end

local function run(files)
    local srcText, srcOrder = {}, {}
    for _, f in ipairs(type(SRC_TEXT) == "table" and SRC_TEXT or {}) do
        srcText[f.name] = f.code
        srcOrder[#srcOrder + 1] = f.name
    end
    local rulesSrc = srcText["Core/Rules.lua"]
    local tocSrc = srcText["Facteur.toc"]

    -- ================================================== [1] shipped and PURE
    do
        check("[1] Core/Rules.lua is in the tree run.js handed in",
            rulesSrc ~= nil)
        local listed = type(tocSrc) == "string"
            and tocSrc:find("Core\\Rules.lua", 1, true) ~= nil
        check("[1] ...and the toc lists Core\\Rules.lua", listed, tostring(tocSrc ~= nil))
        local code = type(rulesSrc) == "string" and codeOf(rulesSrc) or ""
        check("[1] no ns.db read or write in code (comments excluded)",
            not code:find("ns%.db", 1))
        check("[1] no frame is created", not code:find("CreateFrame", 1, true))
        check("[1] no event is registered",
            not code:find("RegisterEvent", 1, true))
        check("[1] no script / timer / poll",
            not code:find("SetScript", 1, true) and not code:find("C_Timer", 1, true)
            and not code:find("OnUpdate", 1, true))
        check("[1] no client API call (C_*)",
            not code:find("C_", 1, true))
        check("[1] no global is written (_G is never touched)",
            not code:find("_G", 1, true))

        -- The module answers with nothing but `ns`: load it ALONE.
        local before = {}
        for k in pairs(_G) do before[k] = true end
        local bare = loadOnly(files, { "Core/Rules.lua" })
        local added = nil
        for k in pairs(_G) do if not before[k] then added = tostring(k) end end
        check("[1] loading it alone writes NO global", added == nil, tostring(added))
        check("[1] ...positive control: it registers ns.Rules from a bare ns",
            type(bare.Rules) == "table" and type(bare.Rules.Resolve) == "function")
        local exposed = 0
        for _ in pairs(type(bare.Rules) == "table" and bare.Rules or {}) do exposed = exposed + 1 end
        check("[1] exactly ONE exported function (Resolve), nothing else", exposed == 1,
            exposed)

        -- Not wired yet: no shipped file reads the module.
        local readers = {}
        for _, name in ipairs(srcOrder) do
            if name ~= "Core/Rules.lua" then
                local text = srcText[name]
                if type(text) == "string" and (text:find("ns.Rules", 1, true)
                    or text:find("Facteur%.Rules", 1) or text:find("_G%.Rules", 1)) then
                    readers[#readers + 1] = name
                end
            end
        end
        check("[1] QM-201 is additive: no shipped file reads ns.Rules yet",
            #readers == 0, table.concat(readers, ", "))
    end

    -- The resolver itself: Core (for ns.SameToon, to pin the local copy) + Rules.
    NS = loadOnly(files, { "Core/Core.lua", "Core/Rules.lua" })
    check("[1] the module loads beside Core and exports Resolve",
        type(NS.Rules) == "table" and type(NS.Rules.Resolve) == "function")
    if type(NS.Rules) ~= "table" or type(NS.Rules.Resolve) ~= "function" then
        out(("\n%d passed, %d failure(s)"):format(passes, failures))
        error("rules: the module did not load")
    end

    -- ================================================== [2] have + want
    do
        -- the field case: Brinwen holds 32 against her own floor of 20
        local r = solve({ bags = 32, floor = 20 })
        check("[2] bags 32 / floor 20 -> mail", r.route == "mail", show(r))
        check("[2] ...qty is the surplus 12", r.qty == 12, show(r))
        check("[2] ...to the bank alt, by full name", r.to == "Amelia Bankerson", show(r))
        check("[2] ...want 20, have 32", r.want == 20 and r.have == 32, show(r))
        check("[2] ...why: Keep 20, mail 12 to Amelia",
            r.why == "Keep 20, mail 12 to Amelia", show(r))
        check("[2] ...direction is OUT", r.direction == "out", show(r))

        -- the floor's own boundary: not one unit is surplus
        local atFloor = solve({ bags = 20, floor = 20 })
        check("[2] bags 20 / floor 20 -> keep", atFloor.route == "keep", show(atFloor))
        check("[2] ...qty 0, nothing mailed", atFloor.qty == 0 and atFloor.to == nil, show(atFloor))
        check("[2] ...why: Keep 20", atFloor.why == "Keep 20", show(atFloor))

        -- short: the module may never fabricate a send
        local demand = { { toon = "Brinwen", floor = 20, held = 12 } }
        local short = solve({ bags = 5, floor = 20, demand = demand })
        check("[2] bags 5 / floor 20 -> demand", short.route == "demand", show(short))
        check("[2] ...gap 15 (the floor's shortfall)", short.gap == 15, show(short))
        check("[2] ...qty 0 and to nil: no fabricated send",
            short.qty == 0 and short.to == nil, show(short))
        check("[2] ...why: Keep 5, short 15", short.why == "Keep 5, short 15", show(short))
        check("[2] ...the demand list is echoed for QM-202",
            type(short.demand) == "table" and #short.demand == 1)
        check("[2] ...direction is IN", short.direction == "in", show(short))

        -- short with no supply/demand source: plain keep, no phantom demand
        local alone = solve({ bags = 5, floor = 20, noBank = true })
        check("[2] bags 5 / floor 20, no bank and no demand -> keep 5",
            alone.route == "keep" and alone.qty == 0, show(alone))
        check("[2] ...why: Keep 5", alone.why == "Keep 5", show(alone))

        -- no floor at all: nothing is surplus, so the default route holds
        local floored = solve({ bags = 7 })
        check("[2] no floor, nothing named -> hold the lot", floored.route == "keep"
            and floored.qty == 0, show(floored))
        check("[2] ...want is 0 and floor is nil", floored.want == 0 and floored.floor == nil,
            show(floored))

        -- a floor of 0 is NO floor (the shipped cap pass' own rule), never
        -- "keep nothing and mail the lot"
        local zero = solve({ bags = 12, floor = 0 })
        check("[2] a floor of 0 reads as no floor: held, not mailed",
            zero.route == "keep" and zero.qty == 0 and zero.floor == nil
            and zero.want == 0, show(zero))
    end

    -- ================================================== [3] route (veto)
    do
        -- QM-200: the player's keep veto does NOT eat the floor's quantity
        local veto = solve({ bags = 32, floor = 20, override = "keep" })
        check("[3] override.keep + floor -> the floor still mails the surplus",
            veto.route == "mail" and veto.qty == 12 and veto.to == "Amelia Bankerson",
            show(veto))
        check("[3] ...and says exactly what the automatic row said",
            veto.why == "Keep 20, mail 12 to Amelia", show(veto))

        -- ...but with no floor there is no surplus to mail
        local vetoNoFloor = solve({ bags = 32, override = "keep" })
        check("[3] override.keep + no floor -> keep the lot",
            vetoNoFloor.route == "keep" and vetoNoFloor.qty == 0, show(vetoNoFloor))
        check("[3] ...why: Keep 32", vetoNoFloor.why == "Keep 32", show(vetoNoFloor))

        -- a named route acts on the surplus ONLY, and never mails it home
        local vend = solve({ bags = 32, floor = 20, override = "vendor" })
        check("[3] override.vendor + floor -> vendor the surplus",
            vend.route == "vendor" and vend.qty == 12, show(vend))
        check("[3] ...nothing is mailed to the bank by this module",
            vend.to == nil and vend.direction == nil, show(vend))
        check("[3] ...why: Keep 20, vendor 12", vend.why == "Keep 20, vendor 12", show(vend))

        local vendAll = solve({ bags = 32, override = "vendor" })
        check("[3] override.vendor + no floor -> vendor all 32",
            vendAll.route == "vendor" and vendAll.qty == 32, show(vendAll))
        check("[3] ...why: Vendor 32", vendAll.why == "Vendor 32", show(vendAll))

        local mailed = solve({ bags = 32, override = "mail" })
        check("[3] override.mail + no floor -> the whole stack travels",
            mailed.route == "mail" and mailed.qty == 32, show(mailed))
        check("[3] ...why keeps the shipped shape: Keep 0, send the rest",
            mailed.why == "Keep 0, send the rest", show(mailed))

        -- the caller's automatic call is the default route
        local auto = solve({ bags = 32, floor = 20, auto = "vendor" })
        check("[3] facts.verdict (automatic) routes the surplus",
            auto.route == "vendor" and auto.qty == 12, show(auto))
        local autoShort = solve({ bags = 20, floor = 20, auto = "vendor" })
        check("[3] ...and an automatic route with no surplus keeps",
            autoShort.route == "keep" and autoShort.qty == 0, show(autoShort))

        -- an unknown word never invents a route
        local junk = solve({ bags = 32, floor = 20, override = "smelt" })
        check("[3] an unknown override falls back to the automatic call",
            junk.route == "mail" and junk.qty == 12, show(junk))

        -- every named local route acts on the surplus, and says which
        local names = { { "auction", "Keep 20, sell 12" }, { "disenchant", "Keep 20, disenchant 12" },
                        { "bank", "Keep 20, bank 12" } }
        local named = 0
        for _, pair in ipairs(names) do
            local row = solve({ bags = 32, floor = 20, override = pair[1] })
            if row.route == pair[1] and row.qty == 12 and row.why == pair[2] then
                named = named + 1
            end
        end
        check("[3] auction / disenchant / bank each act on the surplus with their own sentence",
            named == 3, named)

        -- `to` is the MAIL destination only: the auction's poster is the caller's
        -- own state.bank, so the answer must not name a second destination
        local sold = solve({ bags = 32, floor = 20, override = "auction" })
        check("[3] a local route names no mail destination (the poster is state.bank)",
            sold.to == nil and sold.direction == nil, show(sold))

        -- nothing to mail to: the row holds, and the number it prints is what the
        -- toon KEEPS -- the floor when one is in force, the whole stack when none
        local stranded = solve({ bags = 32, floor = 20, override = "mail", noBank = true })
        check("[3] override.mail with no bank alt -> keep, never a phantom send",
            stranded.route == "keep" and stranded.qty == 0 and stranded.to == nil,
            show(stranded))
        check("[3] ...why: Keep 20 (no bank alt)",
            stranded.why == "Keep 20 (no bank alt)", show(stranded))
        local strandedAll = solve({ bags = 32, override = "mail", noBank = true })
        check("[3] ...a held stack is never reported as Keep 0",
            strandedAll.why == "Keep 32 (no bank alt)", show(strandedAll))
    end

    -- ================================================== [4] the bank alt
    do
        local sink = solve({ toon = "Amelia Bankerson", bags = 32, floor = 20 })
        check("[4] bank alt -> keep everything", sink.route == "keep" and sink.qty == 0, show(sink))
        check("[4] ...no mail, no destination", sink.to == nil and sink.direction == nil, show(sink))
        check("[4] ...the floor is not read into want (want 0, floor still echoed)",
            sink.want == 0 and sink.floor == 20, show(sink))
        check("[4] ...why: Keep 32 here (bank alt)",
            sink.why == "Keep 32 here (bank alt)", show(sink))

        local shortSink = solve({ toon = "Amelia Bankerson", bags = 5, floor = 20,
            demand = { { toon = "Brinwen", floor = 20, held = 12 } } })
        check("[4] bank alt is never short: no demand row", shortSink.route ~= "demand",
            show(shortSink))
        check("[4] ...and no demand echo at all, even when the caller supplies one",
            shortSink.demand == nil, tostring(shortSink.demand))
        local sinkDemand = solve({ toon = "Amelia Bankerson", bags = 32, floor = 20,
            demand = { { toon = "Brinwen", floor = 20, held = 12 } } })
        check("[4] ...a sink with a full stack echoes no demand either",
            sinkDemand.demand == nil and sinkDemand.route == "keep",
            tostring(sinkDemand.demand))

        -- the local name rule must agree with Core's ns.SameToon (it is a copy)
        local pairs_ = {
            { "Amelia", "Amelia Bankerson" },
            { "amelia", "AMELIA BANKERSON" },
            { " Amelia ", "Amelia" },
            { "Brinwen", "Amelia Bankerson" },
            { "Nocturne", "Nocturne Shadowglide" },
        }
        local agree = 0
        for _, pair in ipairs(pairs_) do
            local r = solve({ toon = pair[1], bank = pair[2], bags = 1 })
            local detected = type(r.why) == "string" and r.why:find("bank alt", 1, true) ~= nil
            if detected == NS.SameToon(pair[1], pair[2]) then agree = agree + 1 end
        end
        check("[4] bank-alt detection agrees with Core's ns.SameToon on every fixture",
            agree == #pairs_, agree .. "/" .. #pairs_)
    end

    -- ================================================== [5] the hard gates
    do
        -- BOUND: cannot be mailed, cannot be auctioned
        local boundV = solve({ bags = 32, floor = 20, bound = true, auto = "vendor" })
        check("[5] bound + automatic vendor -> a local route on the whole stack",
            boundV.route == "vendor" and boundV.qty == 32, show(boundV))
        check("[5] ...the floor cannot retain units it cannot mail",
            boundV.want == 0 and boundV.surplus == 32, show(boundV))
        check("[5] ...gate is reported", boundV.gate == "bound", show(boundV))

        local boundMail = solve({ bags = 32, floor = 20, bound = true, override = "mail" })
        check("[5] bound + override.mail -> the mail is VETOED",
            boundMail.route == "keep" and boundMail.qty == 0, show(boundMail))
        check("[5] ...nothing is mailed", boundMail.to == nil, show(boundMail))
        check("[5] ...why names the gate: Bound", boundMail.why == "Bound", show(boundMail))

        local boundAuto = solve({ bags = 32, floor = 20, bound = true, auto = "auction" })
        check("[5] bound + automatic auction -> vetoed too",
            boundAuto.route == "keep" and boundAuto.qty == 0, show(boundAuto))

        local boundKeep = solve({ bags = 32, floor = 20, bound = true, override = "keep" })
        check("[5] bound + override.keep + floor -> still no mail",
            boundKeep.route == "keep" and boundKeep.qty == 0, show(boundKeep))

        -- one verb family, one spelling: a gated local route opens its sentence
        -- with the same capitalised verb the ungated surplus ladder uses
        local boundVend = solve({ bags = 32, floor = 20, bound = true, override = "vendor" })
        check("[5] bound + override.vendor -> the whole stack sells",
            boundVend.route == "vendor" and boundVend.qty == 32, show(boundVend))
        check("[5] ...and the sentence is capitalised like the ladder's: Vendor 32",
            boundVend.why == "Vendor 32", show(boundVend))
        local conjVendCap = solve({ bags = 5, conjured = true, override = "vendor" })
        check("[5] conjured + override.vendor reads Vendor 5",
            conjVendCap.why == "Vendor 5", show(conjVendCap))

        -- QUEST: stays, whatever the route or the floor says
        local quest = solve({ bags = 3, floor = 20, quest = true, override = "vendor" })
        check("[5] quest + override.vendor -> keep, stays", quest.route == "keep"
            and quest.qty == 0 and quest.to == nil, show(quest))
        check("[5] ...why: Quest item", quest.why == "Quest item", show(quest))
        local questSurplus = solve({ bags = 32, floor = 20, quest = true })
        check("[5] quest + a surplus over the floor -> still no mail",
            questSurplus.qty == 0 and questSurplus.route == "keep", show(questSurplus))

        -- EQUIP SET: never handled
        local set = solve({ bags = 4, floor = 20, equipSet = "PVP", override = "vendor" })
        check("[5] equipSet + override.vendor -> keep, never handled",
            set.route == "keep" and set.qty == 0, show(set))
        check("[5] ...why names the set: In equipment set PVP",
            set.why == "In equipment set PVP", show(set))
        local setBare = solve({ bags = 4, equipSet = true })
        check("[5] ...a flag with no name still reads", setBare.why == "In an equipment set",
            show(setBare))
        local setSurplus = solve({ bags = 32, floor = 20, equipSet = "PVP" })
        check("[5] equipSet beats the floor too", setSurplus.qty == 0, show(setSurplus))

        -- CONJURED: never mailed
        local conj = solve({ bags = 5, floor = 20, conjured = true, override = "mail" })
        check("[5] conjured + override.mail -> the mail is VETOED",
            conj.route == "keep" and conj.qty == 0, show(conj))
        check("[5] ...why names the gate: Conjured", conj.why == "Conjured", show(conj))
        local conjVend = solve({ bags = 5, conjured = true, auto = "vendor" })
        check("[5] ...but a local route is still allowed", conjVend.route == "vendor"
            and conjVend.qty == 5, show(conjVend))

        -- the precedence: a quest item that is also a set piece still reads "Quest item"
        local both = solve({ bags = 2, quest = true, equipSet = "PVP", bound = true })
        check("[5] quest wins over equipSet / bound in the sentence",
            both.why == "Quest item" and both.gate == "quest", show(both))
    end

    -- ================================================== [6] ledger x floor
    do
        -- QM-100: the bank mailed this here; with no floor, it stays
        local here = solve({ bags = 32, auto = "mail", sentBy = "Amelia Bankerson" })
        check("[6] sentBy = bank + no floor -> keep the lot, never bounce it back",
            here.route == "keep" and here.qty == 0, show(here))
        check("[6] ...why: Sent here by Amelia", here.why == "Sent here by Amelia", show(here))
        check("[6] ...the sender is echoed", here.sentBy == "Amelia Bankerson", show(here))

        -- QM-194 x QM-100: the floor owns the quantity, only the surplus returns
        local back = solve({ bags = 32, floor = 20, auto = "mail", sentBy = "Amelia" })
        check("[6] sentBy = bank + floor -> keeps want, mails only the surplus",
            back.route == "mail" and back.qty == 12 and back.want == 20, show(back))

        -- a sender that is not the bank suppresses nothing (the same state, one field different)
        local other = solve({ bags = 32, auto = "mail", sentBy = "Nocturne Shadowglide" })
        check("[6] sentBy = somebody else -> the automatic route stands",
            other.route == "mail" and other.qty == 32, show(other))

        -- the ledger suppresses the MAIL route ONLY: a route the player named
        -- still wins (Judge.lua asks the override first and reads the ledger after)
        local vendHome = solve({ bags = 32, override = "vendor", sentBy = "Amelia Bankerson" })
        check("[6] sentBy = bank + override.vendor -> the named route wins",
            vendHome.route == "vendor" and vendHome.qty == 32, show(vendHome))
        check("[6] ...and nothing is mailed home",
            vendHome.to == nil and vendHome.direction == nil, show(vendHome))
        check("[6] ...reads Vendor 32, the ladder's own sentence",
            vendHome.why == "Vendor 32", show(vendHome))
        local namedAgainst = 0
        for _, name in ipairs({ "auction", "disenchant", "bank" }) do
            local row = solve({ bags = 32, floor = 20, override = name, sentBy = "Amelia" })
            if row.route == name and row.qty == 12 then namedAgainst = namedAgainst + 1 end
        end
        check("[6] ...auction / disenchant / bank keep their surplus against the ledger",
            namedAgainst == 3, namedAgainst)

        -- QM-100 x QM-194, acceptance-shaped: keep + floor + a letter from the bank
        local keepBack = solve({ bags = 32, floor = 20, override = "keep",
            sentBy = "Amelia Bankerson" })
        check("[6] sentBy = bank + override.keep + floor -> the floor still mails 12",
            keepBack.route == "mail" and keepBack.qty == 12
            and keepBack.to == "Amelia Bankerson", show(keepBack))

        -- ...and with no floor the ledger explains a HELD row, it does not reach
        -- into a route the player named
        local keepHere = solve({ bags = 32, override = "keep", sentBy = "Amelia Bankerson" })
        check("[6] sentBy = bank + override.keep, no floor -> keep the lot",
            keepHere.route == "keep" and keepHere.qty == 0, show(keepHere))
        check("[6] ...reads Keep 32: the ledger never owns a held row",
            keepHere.why == "Keep 32", show(keepHere))

        -- the same held letter, asked for by the override instead of the caller
        local overMail = solve({ bags = 32, override = "mail", sentBy = "Amelia" })
        check("[6] ...override.mail + sentBy -> the same held letter",
            overMail.route == "keep" and overMail.why == "Sent here by Amelia", show(overMail))
    end

    -- ================================================== [7] the invariants
    do
        -- a stack that straddles the floor splits: 47 against a floor of 20
        local split = solve({ bags = 47, floor = 20 })
        check("[7] a straddling stack splits: 47 / floor 20 -> mail 27, keep 20",
            split.route == "mail" and split.qty == 27 and split.want == 20, show(split))

        -- NEVER a quantity larger than the bags, in any state
        local fixtures = {
            { bags = 32, floor = 20 }, { bags = 5, floor = 20 }, { bags = 47, floor = 20 },
            { bags = 32, floor = 20, override = "keep" }, { bags = 32, override = "vendor" },
            { bags = 32, floor = 20, override = "vendor" }, { bags = 0, floor = 20 },
            { bags = 32, floor = 20, bound = true, auto = "vendor" },
            { bags = 32, floor = 20, sentBy = "Amelia Bankerson" },
            { bags = 12, floor = 20, demand = { { toon = "X", floor = 20, held = 8 } } },
            { toon = "Amelia Bankerson", bags = 99, floor = 20 },
        }
        local bad
        for _, opts in ipairs(fixtures) do
            local r = solve(opts)
            if type(r) ~= "table" or type(r.qty) ~= "number" or r.qty < 0 or r.qty > r.have then
                bad = bad or ("qty " .. tostring(type(r) == "table" and r.qty) .. " / have "
                    .. tostring(type(r) == "table" and r.have))
            end
        end
        check("[7] qty never exceeds the bags and is never negative (11 fixtures)",
            bad == nil, tostring(bad))

        -- the three numbers are never summed into a decision
        local split_ = solve({ bags = 5, atBank = 100, inMail = 50, floor = 20,
            demand = { { toon = "Brinwen", floor = 20, held = 12 } } })
        check("[7] bank + mail are carried, never summed: have stays 5",
            split_.have == 5 and split_.atBank == 100 and split_.inMail == 50, show(split_))
        check("[7] ...and the shortfall is still demand 15, not a keep of 155",
            split_.route == "demand" and split_.gap == 15, show(split_))

        -- corrupt input degrades to a hold, never an error
        local okNeg, neg = pcall(solve, { bags = -5, floor = 20, noBank = true })
        check("[7] a negative bag count clamps to 0", okNeg and neg.have == 0
            and neg.route == "keep", okNeg and show(neg) or tostring(neg))
        local okJunk, junk = pcall(solve, { bags = "twelve", floor = "twenty" })
        check("[7] a word where a count belongs reads 0, no error",
            okJunk and junk.have == 0 and junk.want == 0, okJunk and show(junk) or tostring(junk))
        local okNil, nilState = pcall(NS.Rules.Resolve, nil, ITEM)
        check("[7] a nil state answers keep 0 instead of throwing",
            okNil and type(nilState) == "table" and nilState.route == "keep"
            and nilState.have == 0, okNil and show(nilState) or tostring(nilState))

        -- the state is never mutated (a resolver that writes is a second owner)
        local s = make({ bags = 32, floor = 20, override = "keep", sentBy = "Amelia" })
        local function signature()
            return ("%s|%s|%s|%s|%s|%s|%d"):format(tostring(s.held.bags), tostring(s.held.bank),
                tostring(s.held.mail), tostring(s.floors[ITEM]), tostring(s.override.verdict),
                tostring(s.sentBy), #s.demand)
        end
        local before = signature()
        NS.Rules.Resolve(s, ITEM)
        local after = signature()
        check("[7] the caller's state is not mutated", before == after, before .. " -> " .. after)
    end

    out(("\n%d passed, %d failure(s)"):format(passes, failures))
    if failures > 0 then error("rules failures: " .. failures) end
end

_G.RUN = run
