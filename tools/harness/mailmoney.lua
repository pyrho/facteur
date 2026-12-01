-- mailmoney.lua -- QM-007 evidence: the mail money path. Run AFTER harness.lua
-- (it supplies the strict widget/API stub):
--
--   node run.js <addonDir> harness.lua mailmoney.lua
--
-- The world below is a transliteration of what Forever's own Blizzard source does
-- (read with hated-wow-mcp, flavor forever), NOT a stub that agrees with the addon:
--   * MoneyInputFrame_SetCopper / _GetCopper     Blizzard_MoneyFrame/Mainline/MoneyInputFrame.lua:29,53
--   * SendMailSendMoneyButton (CheckButton id 1) and SendMailCODButton (id 2)
--                                                Blizzard_MailFrame/MailFrame.xml:772,782
--   * SendMailMoneyButton is the Frame AROUND the money boxes: no SetChecked
--                                                Blizzard_MailFrame/MailFrame.xml:744
--   * pressSend() below                          Blizzard_MailFrame/MailFrame.lua:1256-1274
--     (SetSendMailMoney(0) first: the setter's value never survives the click)
-- This file never presses Send for real: pressSend() only computes what Blizzard's
-- handler would have sent, from the page state the addon left.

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
local function has(text, needle) return text:find(needle, 1, true) ~= nil end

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

-- ----------------------------------------------------------- the mail page
local function EditBox()
    local e = { text = "" }
    function e:GetText() return self.text end
    function e:SetText(t) self.text = tostring(t) end
    function e:GetNumber() return tonumber(self.text) or 0 end
    function e:SetNumber(n) self.text = tostring(math.floor(n)) end
    return e
end

local function CheckButton()
    local b = { checked = false, sets = 0 }
    function b:SetChecked(v)
        self.sets = self.sets + 1
        if not self.stuck then self.checked = v and true or false end
    end
    function b:GetChecked() return self.checked end
    return b
end

--- Build the Send Mail page the way Forever's XML does, install it as globals,
--- and return handles + spies. opts: noSetCopper, noGetCopper, noBoxes, noFrame,
--- noRadio, setCopperThrows, setCopperNoop, radioThrows, radioStuck, noSetter,
--- setterThrows.
local function mailPage(opts)
    opts = opts or {}
    local w = { log = {}, setterCalls = {}, setCopperCalls = {}, sendCalls = 0, touchedContainer = {} }
    local function log(s) w.log[#w.log + 1] = s end

    w.mail = CreateFrame("Frame", "MailFrame", UIParent)
    CreateFrame("EditBox", "SendMailNameEditBox", UIParent)
    CreateFrame("EditBox", "SendMailSubjectEditBox", UIParent)

    if not opts.noFrame then
        local frame = { gold = EditBox(), silver = EditBox(), copper = EditBox() }
        w.input = frame
        _G.SendMailMoney = frame
        if not opts.noBoxes then
            _G.SendMailMoneyGold, _G.SendMailMoneySilver, _G.SendMailMoneyCopper =
                frame.gold, frame.silver, frame.copper
        end
        if not opts.noGetCopper then
            -- Blizzard's own, MoneyInputFrame.lua:29 (string + number arithmetic as written)
            _G.MoneyInputFrame_GetCopper = function(f)
                local total = 0
                local c, s, g = f.copper:GetText(), f.silver:GetText(), f.gold:GetText()
                if c ~= "" then total = total + c end
                if s ~= "" then total = total + (s * 100) end
                if g ~= "" then total = total + (g * 10000) end
                return total
            end
        end
        if not opts.noSetCopper then
            -- Blizzard's own, MoneyInputFrame.lua:53
            _G.MoneyInputFrame_SetCopper = function(f, money)
                log("MoneyInputFrame_SetCopper")
                w.setCopperCalls[#w.setCopperCalls + 1] = { f, money }
                if opts.setCopperThrows then error("SetCopper exploded", 0) end
                if opts.setCopperNoop then return end
                local gold = math.floor(money / 10000)
                local silver = math.floor((money - gold * 10000) / 100)
                local copper = money % 100
                if f.copper:GetNumber() ~= copper then f.copper:SetNumber(copper) end
                if f.silver:GetNumber() ~= silver then f.silver:SetNumber(silver) end
                if f.gold:GetNumber() ~= gold then f.gold:SetNumber(gold) end
            end
        end
    end

    -- SendMailMoneyButton: the Frame around the boxes. Any touch is recorded.
    _G.SendMailMoneyButton = setmetatable({}, { __index = function(_, k)
        w.touchedContainer[#w.touchedContainer + 1] = tostring(k)
        return nil
    end })

    w.cod = CheckButton()
    _G.SendMailCODButton = w.cod
    if not opts.noRadio then
        w.radio = CheckButton()
        w.radio.stuck = opts.radioStuck
        local realSet = w.radio.SetChecked
        function w.radio:SetChecked(v)
            log("SendMailSendMoneyButton:SetChecked")
            if opts.radioThrows then error("radio exploded", 0) end
            return realSet(self, v)
        end
        _G.SendMailSendMoneyButton = w.radio
    end

    if not opts.noSetter then
        -- The setter stores a value. It is NOT what Send reads (see pressSend).
        override("SetSendMailMoney", function(c)
            log("SetSendMailMoney")
            w.setterCalls[#w.setterCalls + 1] = c
            if opts.setterThrows then error("setter exploded", 0) end
            w.setterStored = c
        end)
        override("GetSendMailMoney", function() return w.setterStored or 0 end)
    end

    -- Never sent for the user: any of these firing is a failure.
    override("SendMail", function() w.sendCalls = w.sendCalls + 1 end)
    override("SendMailFrame_SendMail", function() w.sendCalls = w.sendCalls + 1 end)

    --- What SendMailButtonMixin:OnClick (MailFrame.lua:1256-1274) would send from
    --- the page as it stands now. { money = n, cod = n }
    function w.pressSend()
        local copper = _G.MoneyInputFrame_GetCopper(_G.SendMailMoney)
        local sent = { money = 0, cod = 0 }          -- SetSendMailCOD(0); SetSendMailMoney(0)
        if _G.SendMailSendMoneyButton:GetChecked() then
            if copper > 0 then sent.money = copper end
        else
            if copper > 0 then sent.cod = copper end
        end
        return sent
    end
    return w
end

local function run(files)
    local clock = 1000
    local inCombat = false
    local chat = {}
    local realPrint = _G.print

    local function world()
        reset()
        override("GetTime", function() return clock end)
        override("InCombatLockdown", function() return inCombat end)
        override("C_Container", {
            GetContainerNumSlots = function() return 0 end,
            GetContainerItemLink = function() return nil end,
            GetContainerItemInfo = function() return nil end,
        })
        for i in pairs(chat) do chat[i] = nil end
        _G.print = function(...)
            local parts = {}
            for i = 1, select("#", ...) do parts[#parts + 1] = tostring((select(i, ...))) end
            chat[#chat + 1] = table.concat(parts, " ")
        end
    end
    local function chatHas(needle)
        for _, line in ipairs(chat) do if has(line, needle) then return true end end
        return false
    end
    -- The mail block's own money line: the LAST "money      :" line of a
    -- Build("mail") text (the full dump's money section comes first).
    local function moneyLine(text)
        local last = "<none>"
        for line in text:gmatch("money      : ([^\n]*)") do last = line end
        return last
    end

    -- ================================================================== 0
    -- The stub is faithful: Blizzard's Send discards the setter's value and
    -- reads the input frame. (This is the bug the card describes.)
    world()
    do
        local w = mailPage()
        _G.SetSendMailMoney(999)
        w.radio:SetChecked(true)
        check("[0] stub: the setter's value does NOT survive a Send press (Blizzard zeroes it)",
            w.pressSend().money == 0, w.pressSend().money)
        _G.MoneyInputFrame_SetCopper(_G.SendMailMoney, 999)
        check("[0] stub: the input frame IS what Send reads", w.pressSend().money == 999, w.pressSend().money)
        w.radio:SetChecked(false)
        check("[0] stub: radio off -> the same amount would go as C.O.D.",
            w.pressSend().cod == 999 and w.pressSend().money == 0)
    end

    -- ================================================================== 1
    -- Card evidence 1: setter stores, input frame is the truth -> the addon calls
    -- MoneyInputFrame_SetCopper and ticks the radio.
    world()
    do
        local w = mailPage()
        local ns = loadFresh(files)
        local errs = ns.CallStats().errors
        local ok, why = ns.Mail:FillMoney("Brigid", 12345)
        check("[1] FillMoney succeeds", ok == true, why)
        check("[1] MoneyInputFrame_SetCopper was called once, on SendMailMoney, with the copper",
            #w.setCopperCalls == 1 and w.setCopperCalls[1][1] == _G.SendMailMoney and w.setCopperCalls[1][2] == 12345,
            #w.setCopperCalls)
        check("[1] the Send Money radio is ticked (SendMailSendMoneyButton:GetChecked)",
            w.radio:GetChecked() == true)
        check("[1] radio first, then the input frame",
            w.log[1] == "SendMailSendMoneyButton:SetChecked" and w.log[2] == "MoneyInputFrame_SetCopper",
            table.concat(w.log, ">"))
        check("[1] SetSendMailMoney is not called when the input frame took the amount", #w.setterCalls == 0, #w.setterCalls)
        local sent = w.pressSend()
        check("[1] what Blizzard's Send handler would send: 12345 as money, 0 as C.O.D.",
            sent.money == 12345 and sent.cod == 0, sent.money .. "/" .. sent.cod)
        check("[1] the boxes read 1g 23s 45c",
            w.input.gold:GetText() == "1" and w.input.silver:GetText() == "23" and w.input.copper:GetText() == "45")
        check("[1] method=inputframe recorded", ns.Mail.lastMoney.method == "inputframe"
            and ns.Mail.lastMoney.via == "MoneyInputFrame_SetCopper" and ns.Mail.lastMoney.radio == "ticked"
            and ns.Mail.lastMoney.readback == 12345)
        check("[1] the C.O.D. radio is never touched", w.cod.sets == 0, w.cod.sets)
        check("[1] the SendMailMoneyButton container is never touched (it has no SetChecked)",
            #w.touchedContainer == 0, table.concat(w.touchedContainer, ","))
        check("[1] nothing was sent for the user", w.sendCalls == 0)
        check("[1] no ns.Call errors", ns.CallStats().errors == errs, ns.CallStats().errors)
        check("[1] the chat line says ready", chatHas("ready for Brigid - check it and press Send"))
        local text = ns.Debug.Build("mail")
        check("[1] /fac debug mail: method=inputframe", has(text, "method=inputframe copper=12345 to=Brigid"),
            text:match("money      : ([^\n]*)"))
        check("[1] /fac debug mail: which path, the radio, the read-back",
            has(moneyLine(text), "via=MoneyInputFrame_SetCopper radio=ticked readback=12345"), moneyLine(text))
        check("[1] full dump: money section says method=inputframe and what Send will use",
            has(ns.Debug.Build(), "prepared=12345 method=inputframe") and has(ns.Debug.Build(), "inputCopper=12345"),
            ns.Debug.Build():match("money      : ([^\n]*\n[^\n]*)"))
    end

    -- ================================================================== 2
    -- Acceptance case from the card: 1 copper.
    world()
    do
        local w = mailPage()
        local ns = loadFresh(files)
        local ok = ns.Mail:FillMoney("Brigid", 1)
        local sent = w.pressSend()
        check("[2] 1 copper: Send would mail exactly 1c as money", ok == true and sent.money == 1 and sent.cod == 0,
            tostring(sent.money))
        check("[2] 1 copper: boxes are -/-/1", w.input.gold:GetText() == "" and w.input.silver:GetText() == ""
            and w.input.copper:GetText() == "1")
        check("[2] 1 copper: /fac debug mail shows method=inputframe",
            has(ns.Debug.Build("mail"), "method=inputframe copper=1 "))
        out("      sample, as the harness prints it: money      : " .. moneyLine(ns.Debug.Build("mail")))
    end

    -- ================================================================== 3
    -- Card evidence 2: MoneyInputFrame_SetCopper absent -> the three boxes, no error.
    world()
    do
        local w = mailPage({ noSetCopper = true })
        local ns = loadFresh(files)
        local errs = ns.CallStats().errors
        local ok, why = pcall(ns.Mail.FillMoney, ns.Mail, "Brigid", 10203)
        check("[3] no SetCopper: FillMoney does not error", ok and why == true, why)
        check("[3] ...the boxes hold 1g 2s 3c",
            w.input.gold:GetText() == "1" and w.input.silver:GetText() == "2" and w.input.copper:GetText() == "3")
        check("[3] ...the radio was still ticked", w.radio:GetChecked() == true)
        check("[3] ...Send would mail 10203", w.pressSend().money == 10203, w.pressSend().money)
        check("[3] ...the setter is not needed", #w.setterCalls == 0)
        check("[3] ...method=inputframe, via the boxes",
            ns.Mail.lastMoney.method == "inputframe" and has(ns.Mail.lastMoney.via, "SendMailMoneyGold"),
            tostring(ns.Mail.lastMoney.via))
        check("[3] ...no ns.Call errors", ns.CallStats().errors == errs, ns.CallStats().errors)
        check("[3] ...debug says so", has(moneyLine(ns.Debug.Build("mail")), "method=inputframe"), moneyLine(ns.Debug.Build("mail")))
    end
    -- ...and with the getter gone too (the read-back falls back to the boxes).
    world()
    do
        local w = mailPage({ noSetCopper = true, noGetCopper = true })
        local ns = loadFresh(files)
        local ok, why = pcall(ns.Mail.FillMoney, ns.Mail, "Brigid", 10203)
        check("[3b] no SetCopper, no GetCopper: still fills the boxes, no error", ok and why == true, why)
        check("[3b] ...read-back came from the boxes", ns.Mail.lastMoney.readback == 10203, tostring(ns.Mail.lastMoney.readback))
        local g = w.input.gold:GetText() .. "/" .. w.input.silver:GetText() .. "/" .. w.input.copper:GetText()
        check("[3b] ...1/2/3", g == "1/2/3", g)
    end

    -- ================================================================== 4
    -- SetCopper exists but throws: the boxes take over, the throw is recorded.
    world()
    do
        local w = mailPage({ setCopperThrows = true })
        local ns = loadFresh(files)
        local ok, why = ns.Mail:FillMoney("Brigid", 500)
        check("[4] SetCopper throws: the boxes carry the amount and the fill succeeds",
            ok == true and w.pressSend().money == 500, why)
        check("[4] ...the throw is recorded", has(tostring(ns.Mail.lastMoney.inputErr), "SetCopper exploded"),
            tostring(ns.Mail.lastMoney.inputErr))
        check("[4] ...and shown in /fac debug mail", has(moneyLine(ns.Debug.Build("mail")), "SetCopper exploded"),
            moneyLine(ns.Debug.Build("mail")))
    end

    -- ================================================================== 5
    -- SetCopper runs but the frame does not take it (read-back 0): do not claim ready.
    world()
    do
        local w = mailPage({ setCopperNoop = true })
        local ns = loadFresh(files)
        local ok, why = ns.Mail:FillMoney("Brigid", 777)
        check("[5] input frame did not take the amount: refused, not 'ready'",
            ok == false and has(tostring(why), "money box holds"), tostring(why))
        check("[5] ...no 'ready' line in chat", not chatHas("ready for"))
        check("[5] ...debug shows the refusal and the read-back",
            has(moneyLine(ns.Debug.Build("mail")), "refused: the money box holds")
            and has(moneyLine(ns.Debug.Build("mail")), "readback=0"), moneyLine(ns.Debug.Build("mail")))
    end

    -- ================================================================== 6
    -- The radio guards.
    world()
    do
        -- 6a: in combat at the top -> nothing touched.
        local w = mailPage()
        local ns = loadFresh(files)
        inCombat = true
        local ok, why = ns.Mail:FillMoney("Brigid", 5)
        inCombat = false
        check("[6a] combat: refused up front, radio and input frame untouched",
            ok == false and why == "not in combat" and w.radio.sets == 0 and #w.setCopperCalls == 0, tostring(why))
    end
    world()
    do
        -- 6b: combat starts between the entry check and the radio -> the radio step skips, amount not placed.
        local w = mailPage()
        local ns = loadFresh(files)
        local calls = 0
        override("InCombatLockdown", function() calls = calls + 1; return calls >= 2 end)
        local ok, why = ns.Mail:FillMoney("Brigid", 5)
        check("[6b] combat at the radio step: radio not touched, amount not placed",
            ok == false and w.radio.sets == 0 and #w.setCopperCalls == 0 and #w.setterCalls == 0, tostring(why))
        check("[6b] ...the reason names the radio", has(tostring(why), "skipped: in combat"), tostring(why))
        check("[6b] ...debug shows radio=skipped: in combat", has(moneyLine(ns.Debug.Build("mail")), "radio=skipped: in combat"),
            moneyLine(ns.Debug.Build("mail")))
    end
    world()
    do
        -- 6c: SetChecked throws -> pcall'd, refused, the amount is NOT put where it would go as C.O.D.
        local w = mailPage({ radioThrows = true })
        local ns = loadFresh(files)
        local errs = ns.CallStats().errors
        local ok, why = pcall(ns.Mail.FillMoney, ns.Mail, "Brigid", 5)
        check("[6c] radio throws: no error escapes FillMoney", ok == true, why)
        local r1, r2 = ns.Mail.lastMoney.refused, ns.Mail.lastMoney.radio
        check("[6c] ...refused, with the throw recorded", r1 ~= nil and has(tostring(r2), "THREW: radio exploded"), tostring(r2))
        check("[6c] ...the amount was not placed", #w.setCopperCalls == 0 and w.input.copper:GetText() == "")
        check("[6c] ...the throw is counted", ns.CallStats().errors == errs + 1, ns.CallStats().errors)
    end
    world()
    do
        -- 6d: the radio will not stay ticked.
        local w = mailPage({ radioStuck = true })
        local ns = loadFresh(files)
        local ok, why = ns.Mail:FillMoney("Brigid", 5)
        check("[6d] radio stays unticked: refused, amount not placed",
            ok == false and has(tostring(why), "not ticked") and #w.setCopperCalls == 0, tostring(why))
    end

    -- ================================================================== 7
    -- Last ditch: no input frame at all, only the setter.
    world()
    do
        local w = mailPage({ noFrame = true, noRadio = true })
        local ns = loadFresh(files)
        local ok, why = ns.Mail:FillMoney("Brigid", 4242)
        check("[7] no input frame: SetSendMailMoney is the third attempt", ok == true and w.setterCalls[1] == 4242, tostring(why))
        check("[7] ...method=setter", ns.Mail.lastMoney.method == "setter" and ns.Mail.lastMoney.radio == "missing")
        local line = moneyLine(ns.Debug.Build("mail"))
        check("[7] ...debug: method=setter via=SetSendMailMoney", has(line, "method=setter") and has(line, "via=SetSendMailMoney"), line)
    end
    world()
    do
        local w = mailPage({ noFrame = true, noRadio = true, setterThrows = true })
        local ns = loadFresh(files)
        local ok, why = ns.Mail:FillMoney("Brigid", 4242)
        check("[7b] a throwing setter is a refusal, not a 'ready'",
            ok == false and has(tostring(why), "SetSendMailMoney failed") and not chatHas("ready for"), tostring(why))
    end

    -- ================================================================== 8
    -- Nothing to write to at all.
    world()
    do
        mailPage({ noFrame = true, noRadio = true, noSetter = true })
        local ns = loadFresh(files)
        local ok, why = ns.Mail:FillMoney("Brigid", 4242)
        check("[8] nothing to write to: refused", ok == false and has(tostring(why), "no money field"), tostring(why))
        check("[8] ...method=none", ns.Mail.lastMoney.method == "none")
        check("[8] ...debug money section says method=none", has(ns.Debug.Build(), "prepared=0 method=none"),
            ns.Debug.Build():match("money      : ([^\n]*)"))
    end

    -- ================================================================== 9
    -- Existing refusals still stand and touch nothing.
    world()
    do
        local w = mailPage()
        local ns = loadFresh(files)
        local a = ns.Mail:FillMoney("Nocturne", 100)
        local b = ns.Mail:FillMoney("Brigid", 0)
        local c = ns.Mail:FillMoney("", 100)
        w.mail:Hide()
        local d = ns.Mail:FillMoney("Brigid", 100)
        check("[9] self-mail, zero, nobody, closed mailbox: all refused",
            a == false and b == false and c == false and d == false)
        check("[9] ...and none of them touched the radio, the input frame or the setter",
            w.radio.sets == 0 and #w.setCopperCalls == 0 and #w.setterCalls == 0 and w.cod.sets == 0)
        check("[9] nothing sent", w.sendCalls == 0)
    end

    -- ================================================================= 11
    -- QM-010: Mail:MoneyOnMail is the piece Fill mail reuses -- it writes the
    -- amount and the radio on the page it is given, and nothing else.
    world()
    do
        local w = mailPage()
        local ns = loadFresh(files)
        local ok, why = ns.Mail:MoneyOnMail(4200)
        check("[11] MoneyOnMail writes the amount without a recipient", ok == true, why)
        check("[11] ...the radio is ticked and the input frame holds it",
            w.radio:GetChecked() == true and w.pressSend().money == 4200,
            tostring(w.pressSend().money))
        check("[11] ...read-back matches (the record /fac debug mail prints)",
            ns.Mail.lastMoney.readback == 4200 and ns.Mail.lastMoney.prepared == 4200
            and ns.Mail.lastMoney.method == "inputframe",
            tostring(ns.Mail.lastMoney.readback))
        check("[11] ...no recipient is written and nothing is sent",
            _G.SendMailNameEditBox:GetText() == "" and w.sendCalls == 0,
            _G.SendMailNameEditBox:GetText())
        local zero = ns.Mail:MoneyOnMail(0)
        check("[11] 0 copper is refused before anything is touched",
            zero == false and w.radio.sets == 1)
    end

    _G.print = realPrint
    reset()
    out(("\n%d passed, %d failure(s)"):format(passes, failures))
    if failures > 0 then error("mailmoney harness failures: " .. failures) end
end

_G.RUN = run
