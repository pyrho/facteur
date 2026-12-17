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

    -- QM-100: the letter's attachment slots, answering the way the client does.
    -- GetSendMailItem(i) returns itemName, itemID, itemTexture, stackCount, quality
    -- IN THAT ORDER (Blizzard_MailFrame/MailFrame.lua:1300). The stack is 7 and the
    -- quality 1 on purpose: a read of the wrong index yields 1 or a texture string,
    -- never a number that happens to be right. HasSendMailItem(i) is the "is slot i
    -- occupied" call. `w.letter` is the fixture's list: { { id =, name =, count = } }.
    w.letter = {}
    override("HasSendMailItem", function(i) return w.letter[i] ~= nil end)
    override("GetSendMailItem", function(i)
        local it = w.letter[i]
        if not it then return nil end
        return it.name, it.id, "Interface\\Icons\\INV_Fabric_Linen_01", it.count or 7, 1
    end)
    -- The Send button, a plain table so HookScript RECORDS the hook (the strict
    -- widget stub's HookScript is a no-op). w.clickSend() is the click Blizzard's own
    -- OnClick would be followed by.
    w.sendButton = { hooks = {} }
    function w.sendButton:HookScript(event, fn)
        self.hooks[event] = self.hooks[event] or {}
        table.insert(self.hooks[event], fn)
    end
    _G.SendMailMailButton = w.sendButton
    function w.clickSend()
        for _, fn in ipairs(w.sendButton.hooks.OnClick or {}) do fn(w.sendButton) end
    end
    return w
end

local function run(files)
    local clock = 1000
    local inCombat = false
    local chat = {}
    local realPrint = _G.print
    -- QM-100: the wall clock (`time()`, what the ledger and Credits use; GetTime is
    -- the session clock) and the toon being played (UnitName's one return, so
    -- ns.PlayerName() is the first name and a reason reads "Sent here by Amelia").
    local DAY = 86400
    local EPOCH0 = 1796000000
    local epoch, me = EPOCH0, "Nocturne"

    local function world()
        reset()
        epoch, me = EPOCH0, "Nocturne"
        override("time", function() return epoch end)
        override("UnitName", function(unit)
            if unit == "player" then return me end
            return nil
        end)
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

    -- ================================================================= 12
    -- QM-100: "never send back". A trade good (classID 7) is the worst case: its
    -- verdict is `auction`, which on any toon but the bank alt MAILS IT TO HIM --
    -- so an item he sent here is exactly the one that used to bounce.
    local function cloth(count)
        return { itemID = 51001, count = count or 3, link = "item:51001",
            name = "Linen Cloth", classID = 7, bag = 0, slot = 1 }
    end
    -- The real pass: Judge:Verdicts reads the bags through ns.Scan:All(), judges
    -- every slot through Judge:Verdict and then runs ApplyKeepCounts. Only the
    -- bag reader is faked; the rows come out of the production path.
    local function rowsFor(ns, entries)
        ns.Scan.All = function() return entries end
        return ns.Judge:Verdicts()
    end

    -- [1] the branch that already shipped, now pinned: the bank alt set
    -- "Mail to Brinwen"; on Brinwen the row is KEEP and nothing is mailed.
    world()
    do
        local w = mailPage()
        local ns = loadFresh(files)
        ns.db.roles = { bank = "Amelia" }
        me = "Amelia"
        check("[12] the bank alt sets Mail to Brinwen", ns.Judge:SetOverride(51001, "mail", "Brinwen") == true)
        me = "Brinwen"
        local rows = rowsFor(ns, { cloth(3) })
        local row = rows[1]
        check("[12] on Brinwen the row is keep / 'You set this (your own toon)'",
            row and row.verdict == "keep" and row.reason == "You set this (your own toon)",
            row and (tostring(row.verdict) .. " / " .. tostring(row.reason)))
        check("[12] ...it carries no destination",
            row and row.to == nil and ns.Judge.DeliveryTo(row) == nil, row and tostring(row.to))
        check("[12] ...and it is not in the Fill plan", ns.Judge:FirstDeliveryFrom(rows) == nil)
    end

    -- [2] the Fill path: a successful send from the bank alt to Brinwen writes the
    -- ledger, and on Brinwen the row is keep / "Sent here by Amelia".
    world()
    do
        local w = mailPage()
        local ns = loadFresh(files)
        ns.db.roles = { bank = "Amelia" }
        me = "Amelia"
        w.letter = { { id = 51001, name = "Linen Cloth", count = 7 } }
        _G.SendMailNameEditBox:SetText("Brinwen")
        ns.Credits.Stash()                     -- MAIL_SEND_INFO_UPDATE / the Send click
        -- the client's own order: SendMailFrame_Reset() empties the page FIRST
        _G.SendMailNameEditBox:SetText("")
        w.letter = {}
        ns.Credits.Capture()                   -- MAIL_SEND_SUCCESS
        local rec = ns.db.sent and ns.db.sent[51001]
        check("[13] a successful send records to / from / count / stamp",
            type(rec) == "table" and rec.to == "Brinwen" and rec.from == "Amelia"
            and rec.count == 7 and rec.at == epoch,
            rec and ("to=" .. tostring(rec.to) .. " from=" .. tostring(rec.from)
                .. " count=" .. tostring(rec.count) .. " at=" .. tostring(rec.at)))
        me = "Brinwen"
        local rows = rowsFor(ns, { cloth(7) })
        local row = rows[1]
        check("[13] on Brinwen the sent row is keep / 'Sent here by Amelia'",
            row and row.verdict == "keep" and row.reason == "Sent here by Amelia",
            row and (tostring(row.verdict) .. " / " .. tostring(row.reason)))
        check("[13] ...it never yields a destination",
            row and row.to == nil and ns.Judge.DeliveryTo(row) == nil, row and tostring(row.to))
        check("[13] ...and it is not under mail:Amelia", ns.Judge:FirstDeliveryFrom(rows) == nil)
        local text = ns.Debug.Build("mail")
        check("[13] /fac debug names the ledger",
            has(text, "sent: 1 recorded, 1 here (51001 from Amelia"), text:match("sent[^\n]*"))
    end

    -- [3] a refused send writes nothing: no MAIL_SEND_SUCCESS, and a success with
    -- an empty page writes nothing either.
    world()
    do
        local w = mailPage()
        local ns = loadFresh(files)
        me = "Amelia"
        w.letter = { { id = 51001, name = "Linen Cloth", count = 7 } }
        _G.SendMailNameEditBox:SetText("Brinwen")
        ns.Credits.Stash()
        check("[14] a letter that was never sent writes nothing", ns.db.sent == nil)
        _G.SendMailNameEditBox:SetText("Brinwen")
        w.letter = {}
        ns.Mail:StashSent()
        _G.SendMailNameEditBox:SetText("")
        ns.Credits.Capture()
        check("[14] ...a money-only letter records no item", ns.db.sent == nil,
            ns.db.sent and next(ns.db.sent) and tostring(next(ns.db.sent)))
    end

    -- [5]+[6] expiry and the player's override clearing the record.
    world()
    do
        local w = mailPage()
        local ns = loadFresh(files)
        ns.db.roles = { bank = "Amelia" }
        me = "Brinwen"
        ns.db.sent = { [51001] = { to = "Brinwen", from = "Amelia", at = epoch - 31 * DAY, count = 7 } }
        local rows = rowsFor(ns, { cloth(7) })
        local row = rows[1]
        check("[15] a 31-day-old record is ignored", row and not has(tostring(row.reason), "Sent here"),
            row and tostring(row.reason))
        check("[15] ...and it is gone from the save", ns.db.sent[51001] == nil)
        check("[15] ...so the item routes to the bank alt again (today's behaviour)",
            row and row.to == "Amelia" and row.verdict == "auction",
            row and (tostring(row.verdict) .. " -> " .. tostring(row.to)))

        ns.db.sent = { [51001] = { to = "Brinwen", from = "Amelia", at = epoch, count = 7 } }
        ns.Judge:SetOverride(51001, "keep")
        check("[16] the player's override clears the record", ns.db.sent[51001] == nil)
        rows = rowsFor(ns, { cloth(7) })
        row = rows[1]
        check("[16] ...and the override then owns the row",
            row and row.verdict == "keep" and row.reason == "You set this",
            row and (tostring(row.verdict) .. " / " .. tostring(row.reason)))
    end

    -- [7] QM-199: an old save's account-wide floor (`db.minPerToon`) is NOT read
    -- any more. The item used to keep its N here and mail only the surplus; the
    -- retired key changes nothing now, so the whole stack routes as it does with
    -- no floor at all, and the sent-record half of the old rule still holds.
    world()
    do
        local w = mailPage()
        local ns = loadFresh(files)
        ns.db.roles = { bank = "Amelia" }
        me = "Brinwen"
        ns.Synd.Short = function() return {} end     -- nobody is short
        ns.db.minPerToon = { [51001] = 20 }
        local function dump(rows)
            local parts = {}
            for _, r in ipairs(rows) do
                parts[#parts + 1] = ("%s/%s/%dx->%s"):format(tostring(r.verdict),
                    tostring(r.reason), tonumber(r.sendCount or r.keepCount) or 0, tostring(r.to or "-"))
            end
            return table.concat(parts, " | ")
        end
        local rows = rowsFor(ns, { cloth(26) })
        local mailed = 0
        for _, r in ipairs(rows) do if r.to == "Amelia" then mailed = mailed + (r.sendCount or 0) end end
        check("[17] an old minPerToon floor keeps NOTHING here: the 26 route to the bank alt",
            mailed == 26, dump(rows))
        local floorWord = false
        for _, r in ipairs(rows) do
            if has(tostring(r.reason), "Everyone needs") then floorWord = true end
        end
        check("[17] ...and no row says `Everyone needs 20` any more", floorWord == false, dump(rows))
        ns.db.sent = { [51001] = { to = "Brinwen", from = "Amelia", at = epoch, count = 6 } }
        rows = rowsFor(ns, { cloth(26) })
        mailed = 0
        for _, r in ipairs(rows) do if r.to == "Amelia" then mailed = mailed + (r.sendCount or 0) end end
        check("[17] after: nothing is mailed to the sender", mailed == 0 and #rows == 1, dump(rows))
        local row = rows[1]
        check("[17] ...the remaining stack keeps its verdict with no sender sentence",
            row and row.verdict == "keep", dump(rows))
        check("[17] ...and the reason names the sender",
            row and has(tostring(row.reason), "Sent here by Amelia"), row and tostring(row.reason))
        check("[17] ...with no destination anywhere", row and row.to == nil
            and ns.Judge.DeliveryTo(row) == nil)
    end

    -- [7b] the same for a keep CAP: the surplus used to be mailed to the bank alt.
    world()
    do
        local w = mailPage()
        local ns = loadFresh(files)
        ns.db.roles = { bank = "Amelia" }
        me = "Brinwen"
        ns.db.keepCounts = { [51001] = 5 }
        local rows = rowsFor(ns, { cloth(26) })
        local row = rows[1]
        check("[18] before: a cap mails the surplus to the bank alt",
            row and row.to == "Amelia" and row.sendCount == 21,
            row and (tostring(row.verdict) .. " -> " .. tostring(row.to) .. " " .. tostring(row.sendCount)))
        ns.db.sent = { [51001] = { to = "Brinwen", from = "Amelia", at = epoch, count = 21 } }
        rows = rowsFor(ns, { cloth(26) })
        row = rows[1]
        check("[18] after: the sent stack keeps the lot, nothing goes back",
            row and row.verdict == "keep" and row.to == nil and row.sendCount == nil
            and has(tostring(row.reason), "sent here by Amelia"),
            row and (tostring(row.verdict) .. " / " .. tostring(row.reason)))
    end

    -- ================================================================ 12b
    -- QM-194: the SURPLUS half. Brinwen holds 47 Nightfin Soup against her OWN
    -- STOCK floor of 20, and the bank alt has just sent her a letter of it: her
    -- client keeps 20 and mails the other 27 BACK. The floor units never move,
    -- so QM-100's "never send back" ledger is not overruled below the floor.
    local function soup(count, slot)
        return { itemID = 13931, count = count or 1, link = "item:13931",
            name = "Nightfin Soup", classID = 0, subclassID = 0, quality = 1,
            bag = 0, slot = slot or 1 }
    end
    local function mailedTo(rows, who)
        local n = 0
        for _, r in ipairs(rows) do
            if type(r) == "table" and r.to == who then n = n + (tonumber(r.sendCount) or 0) end
        end
        return n
    end
    local function staged(items)
        local n = 0
        for _, it in ipairs(type(items) == "table" and items or {}) do
            n = n + (tonumber(it.count) or 0)
        end
        return n
    end
    local function snap(rows)
        local out = {}
        for _, r in ipairs(rows) do
            out[#out + 1] = tostring(r.verdict) .. "/" .. tostring(r.reason)
                .. "/" .. tostring(r.to or "-") .. "/" .. tostring(r.sendCount or 0)
        end
        return table.concat(out, " | ")
    end

    world()
    do
        local w = mailPage()
        local ns = loadFresh(files)
        ns.db.roles = { bank = "Amelia" }
        me = "Brinwen"
        ns.Synd.Short = function() return {} end     -- nobody is short
        ns.db.stock = { brinwen = { ["13931"] = { hold = 20 } } }
        -- the ledger that used to freeze the whole lot: Amelia sent this item here
        ns.db.sent = { [13931] = { to = "Brinwen", from = "Amelia", at = epoch, count = 40 } }
        local fills = 0
        ns.Mail.Fill = function() fills = fills + 1 end
        local rows = rowsFor(ns, { soup(20, 1), soup(20, 2), soup(7, 3) })
        check("[30] 47 held against a floor of 20: exactly 27 goes back to the bank alt",
            mailedTo(rows, "Amelia") == 27, snap(rows))
        local kept = 0
        for _, r in ipairs(rows) do
            if r.verdict == "keep" then kept = kept + (tonumber(r.keepCount or r.entry.count) or 0) end
        end
        check("[30] ...the floor's own 20 stay in the bags", kept == 20, snap(rows))
        local to, items = ns.Judge:FirstDeliveryFrom(rows)
        check("[30] ...FirstDeliveryFrom stages exactly 27 units for Amelia",
            to == "Amelia" and staged(items) == 27, tostring(to) .. "/" .. tostring(staged(items)))
        check("[30] ...the scan itself mails nothing (one click, one fill)",
            fills == 0, tostring(fills))
        check("[30] ...no second stock book is written (one model, one table)",
            ns.db.stockCap == nil and ns.db.ownFloors == nil, tostring(ns.db.stockCap))
        local text = ns.Debug.Build()
        check("[30] /fac debug says 47 -> keep 20, mail 27 to Amelia",
            has(text, "own floors: 13931 Nightfin Soup held 47, keep 20, mail 27 to Amelia"),
            text:match("own floors[^\n]*") or "<no line>")

        -- the same quantity in ONE stack: the straddling row names both numbers
        rows = rowsFor(ns, { soup(47, 1) })
        check("[31] one 47-stack splits 20/27 and reads 'Mail 27 above your stock of 20 to Amelia'",
            rows[1] and rows[1].verdict == "mail" and rows[1].sendCount == 27
            and rows[1].keepCount == 20
            and rows[1].reason == "Mail 27 above your stock of 20 to Amelia",
            rows[1] and (tostring(rows[1].reason) .. " send=" .. tostring(rows[1].sendCount)
                .. " keep=" .. tostring(rows[1].keepCount)))
        check("[31] ...and the stack count comes from the bag, not the sent ledger",
            ns.db.sent[13931] ~= nil and ns.db.sent[13931].count == 40, "sent book missing")
        local dump = ns.Debug.Build()
        check("[31] ...and /fac debug's row line names the split and the destination",
            has(dump, "mail 47x 13931 Nightfin Soup -> Amelia [Mail 27 above your stock of 20 to Amelia]"),
            dump:match("mail [^\n]*") or "<no row>")

        -- held exactly the floor: nothing to mail (the partner case of QM-193)
        rows = rowsFor(ns, { soup(20, 1) })
        check("[32] held exactly 20 against a floor of 20: no mail row",
            #rows == 1 and rows[1].verdict == "keep" and rows[1].to == nil
            and ns.Judge:FirstDeliveryFrom(rows) == nil, snap(rows))

        -- held under the floor: keep what is here, nothing invented
        rows = rowsFor(ns, { soup(12, 1) })
        check("[33] held 12: no mail row and no fabricated shortfall",
            #rows == 1 and rows[1].verdict == "keep" and rows[1].to == nil
            and not has(tostring(rows[1].reason), "short"), snap(rows))

        -- QM-256: the SECOND branch of the amended BANK reason. Two stacks of
        -- one item, the first already filling the hold: the second stack mails
        -- in FULL, and that is the sentence the player reads. The straddling
        -- branch is [31]; this one used to say "Keep 20, mail 10" and no check
        -- anywhere pinned it, so a revert read as green.
        rows = rowsFor(ns, { soup(25, 1), soup(10, 2) })
        check("[31b] stack one fills the hold (25 vs 20): the split row mails 5",
            rows[1] and rows[1].verdict == "mail" and rows[1].sendCount == 5
            and rows[1].keepCount == 20
            and rows[1].reason == "Mail 5 above your stock of 20 to Amelia", snap(rows))
        check("[31b] ...and the stack behind a full hold mails whole, naming the stock",
            rows[2] and rows[2].verdict == "mail" and rows[2].sendCount == 10
            and rows[2].to == "Amelia" and rows[2].keepCount == nil
            and rows[2].reason == "Mail 10 above your stock of 20 to Amelia",
            rows[2] and (tostring(rows[2].reason) .. " send=" .. tostring(rows[2].sendCount)
                .. " keep=" .. tostring(rows[2].keepCount)))
        -- ...and the player's own call rides the same sentence.
        ns.Judge:SetOverride(13931, "keep")
        rows = rowsFor(ns, { soup(25, 1), soup(10, 2) })
        check("[31b] the full-hold row keeps the 'you set keep' tail",
            rows[2] and rows[2].reason == "Mail 10 above your stock of 20 to Amelia (you set keep)",
            rows[2] and tostring(rows[2].reason))
        ns.Judge:ClearOverride(13931)
    end

    -- [30b] a row the mailbox or the player owns keeps its verdict, exactly as
    -- before the stock floor existed: bound, quest, equipment-set and ROUTE
    -- override rows are all off limits to the cap. QM-200 split the last one out:
    -- a `keep` call is not a route, so with a floor it IS capped (checked below).
    world()
    do
        local w = mailPage()
        local ns = loadFresh(files)
        ns.db.roles = { bank = "Amelia" }
        me = "Brinwen"
        ns.Synd.Short = function() return {} end
        ns.Equip.SetName = function(id) return id == 13934 and "PVP" or nil end
        local bound = { itemID = 13932, count = 10, link = "item:13932", name = "Bound Soup",
            classID = 0, bag = 0, slot = 1, bound = true }
        local quest = { itemID = 13933, count = 10, link = "item:13933", name = "Quest Soup",
            classID = 0, bag = 0, slot = 2, quest = "item" }
        local setItem = { itemID = 13934, count = 10, link = "item:13934", name = "Set Soup",
            classID = 4, subclassID = 1, bag = 0, slot = 3 }
        local entries = { bound, quest, setItem, soup(10, 4) }
        ns.Judge:SetOverride(13931, "vendor")   -- the player owns the soup row's ROUTE
        local before = snap(rowsFor(ns, entries))
        ns.db.stock = { brinwen = {
            ["13932"] = { hold = 5 }, ["13933"] = { hold = 5 },
            ["13934"] = { hold = 5 }, ["13931"] = { hold = 5 },
        } }
        local after = snap(rowsFor(ns, entries))
        check("[34] bound / quest / equipment-set / route-override rows keep their verdict",
            before == after, before .. "  VS  " .. after)
        ns.Judge:ClearOverride(13931)
        -- QM-200: the ONE override the floor outranks -- a `keep` call with a floor
        -- of its own is the quantity rule's business too.
        ns.Judge:SetOverride(13931, "keep")
        local capped = rowsFor(ns, entries)
        local keepRow = capped[4]
        check("[34] a `keep` override WITH a floor is capped: 10 held, floor 5, 5 mailed",
            keepRow and keepRow.verdict == "mail" and keepRow.sendCount == 5
            and keepRow.keepCount == 5 and keepRow.to == "Amelia"
            and keepRow.reason == "Mail 5 above your stock of 5 to Amelia (you set keep)",
            snap(capped))
        ns.Judge:SetOverride(13931, nil)
    end

    -- [30c] QM-199: an old save's "Everyone needs" floor is IGNORED, and the
    -- per-toon book's own hold is the answer that draws.
    world()
    do
        local w = mailPage()
        local ns = loadFresh(files)
        ns.db.roles = { bank = "Amelia" }
        me = "Brinwen"
        ns.Synd.Short = function() return {} end
        ns.db.stock = { brinwen = { ["13931"] = { hold = 20 } } }
        ns.db.minPerToon = { [13931] = 20 }
        local rows = rowsFor(ns, { soup(47, 1) })
        check("[35] the retired everyone-floor does not answer: the per-toon hold does",
            rows[1] and tonumber(rows[1].keepCount) == 20 and tonumber(rows[1].sendCount) == 27
            and not has(tostring(rows[1].reason), "Everyone needs")
            and has(tostring(rows[1].reason), "Mail 27 above your stock of 20 to Amelia"),
            (snap(rows) .. " keep=" .. tostring(rows[1] and rows[1].keepCount)
                .. " send=" .. tostring(rows[1] and rows[1].sendCount)))
    end

    -- [30d] the soft dependency: Orders absent, throwing, or answering a shape
    -- that is not a number leaves today's behaviour and says why. Never throws.
    world()
    do
        local w = mailPage()
        local ns = loadFresh(files)
        ns.db.roles = { bank = "Amelia" }
        me = "Brinwen"
        ns.Synd.Short = function() return {} end
        ns.db.stock = { brinwen = { ["13931"] = { hold = 20 } } }
        local orders = ns.Orders
        -- the control: the SAME bags with no per-toon floor at all (today's answer)
        local stock = ns.db.stock
        ns.db.stock = nil
        local control = snap(rowsFor(ns, { soup(47, 1) }))
        ns.db.stock = stock
        ns.Orders = nil
        local ok, rows = pcall(rowsFor, ns, { soup(47, 1) })
        check("[36] Orders absent: the scan still runs (soft dependency)", ok == true, tostring(rows))
        check("[36] ...and nothing is capped (today's behaviour)",
            ok and snap(rows) == control, ok and (snap(rows) .. "  VS  " .. control) or "-")
        local text = ns.Debug.Build()
        check("[36] .../fac debug says why the floor cap is off",
            has(text, "own floors: none applied (orders module missing)"),
            text:match("own floors[^\n]*") or "<no line>")
        ns.Orders = orders
        ns.Orders.Row = function() error("Orders blew up") end
        local okThrow, rowsThrow = pcall(rowsFor, ns, { soup(47, 1) })
        check("[36] Orders throwing: the scan still runs and caps nothing",
            okThrow == true and snap(rowsThrow) == control, tostring(rowsThrow))
        local textThrow = ns.Debug.Build()
        check("[36] ...and names the throw",
            has(textThrow, "own floors: none applied (orders threw:")
            and not has(textThrow, "hold is not a number"),
            textThrow:match("own floors[^\n]*") or "<no line>")
        ns.Orders.Row = function() return { hold = "twenty" } end
        local okShape, rowsShape = pcall(rowsFor, ns, { soup(47, 1) })
        check("[36] a changed shape (hold not a number) caps nothing either",
            okShape == true and snap(rowsShape) == control, tostring(rowsShape))
        check("[36] ...and says which shape it saw",
            has(ns.Debug.Build(), "own floors: none applied (hold is not a number: twenty)"))
    end

    -- [30e] the QM-100 boundary: a keep CAP with no per-toon floor still keeps
    -- the whole lot and says who sent it -- the floor is the only thing that
    -- lifts the no-bounce rule.
    world()
    do
        local w = mailPage()
        local ns = loadFresh(files)
        ns.db.roles = { bank = "Amelia" }
        me = "Brinwen"
        ns.Synd.Short = function() return {} end
        ns.db.keepCounts = { [13931] = 20 }
        ns.db.sent = { [13931] = { to = "Brinwen", from = "Amelia", at = epoch, count = 40 } }
        local rows = rowsFor(ns, { soup(47, 1) })
        check("[37] no per-toon floor: the sent ledger still keeps the lot",
            rows[1] and rows[1].verdict == "keep" and rows[1].to == nil
            and has(tostring(rows[1].reason), "sent here by Amelia"), snap(rows))
    end

    -- [8] /fac debug: one line, read-only and idempotent.
    world()
    do
        local w = mailPage()
        local ns = loadFresh(files)
        me = "Brinwen"
        local function firstDiff(x, y)
            for i = 1, math.min(#x, #y) do
                if x:sub(i, i) ~= y:sub(i, i) then
                    return ("at %d: [%s] vs [%s]"):format(i, x:sub(math.max(1, i - 40), i + 40),
                        y:sub(math.max(1, i - 40), i + 40))
                end
            end
            return ("lengths %d/%d"):format(#x, #y)
        end
        local empty = ns.Debug.Build("mail")
        check("[19] an empty book says 'sent: none'",
            empty:find("sent%s*: sent: none") ~= nil, empty:match("sent[^\n]*"))
        ns.db.sent = { [51001] = { to = "Brinwen", from = "Amelia", at = epoch - 2 * DAY, count = 7 },
                       [51002] = { to = "Nocturne", from = "Amelia", at = epoch, count = 1 } }
        local a = ns.Debug.Build("mail")
        local b = ns.Debug.Build("mail")
        check("[19] the sent line reads '2 recorded, 1 here (51001 from Amelia 2d)'",
            has(a, "sent: 2 recorded, 1 here (51001 from Amelia 2d)"), a:match("sent[^\n]*"))
        -- the LINE is idempotent (the rest of the dump carries session counters that
        -- legitimately move between two calls: `ns.Call since login ... calls=`)
        local la, lb = a:match("sent%s*: ([^\n]*)"), b:match("sent%s*: ([^\n]*)")
        check("[19] ...two dumps in a row print the same sent line (read-only)",
            la ~= nil and la == lb, firstDiff(tostring(la), tostring(lb)))
        check("[19] ...and the book did not move",
            ns.db.sent[51001] ~= nil and ns.db.sent[51002] ~= nil)
    end

    -- [9] the cap: at most 500 ids, the OLDEST dropped first, so a long-lived
    -- save cannot grow without bound.
    world()
    do
        local w = mailPage()
        local ns = loadFresh(files)
        me = "Amelia"
        local book = {}
        for i = 1, 500 do
            book[10000 + i] = { to = "Brinwen", from = "Amelia",
                at = epoch - (501 - i) * 60, count = 1 }
        end
        ns.db.sent = book
        w.letter = { { id = 51001, name = "Linen Cloth", count = 1 } }
        _G.SendMailNameEditBox:SetText("Brinwen")
        ns.Credits.Stash()
        _G.SendMailNameEditBox:SetText("")
        w.letter = {}
        ns.Credits.Capture()
        local n = 0
        for _ in pairs(ns.db.sent) do n = n + 1 end
        check("[20] the book is capped at 500 ids", n == 500, n)
        check("[20] ...the oldest id went first", ns.db.sent[10001] == nil and ns.db.sent[10002] ~= nil)
        check("[20] ...and the new send is recorded", ns.db.sent[51001] ~= nil)
    end

    -- ================================================================= 13
    -- QM-103: the mailbox is the boundary. A soulbound item never gets a
    -- destination, never reaches an attach click, and a fill names it instead of
    -- letting the client reject the attachment.
    -- The world is splitstack's container/cursor/mail model cut down to what Fill
    -- touches: bag 0 holds the bound plate (slot 1) and a loose stack of cloth
    -- (slot 2), so one fill can mix an impossible row with a possible one.
    local PLATE_LINK = "|cffa335ee|Hitem:51002::::::::10:::::|h[Bound Plate]|h|r"
    local LINEN_LINK = "|cff9d9d9d|Hitem:2589::::::::10:::::|h[Linen Cloth]|h|r"
    local function boundPlate(bindType)
        return { itemID = 51002, count = 1, link = PLATE_LINK, name = "Bound Plate",
            classID = 4, subclassID = 4, quality = 4, sellPrice = 5000,
            bag = 0, slot = 1, bound = true, bindType = bindType or 1 }
    end
    local function linen(count, slot)
        return { itemID = 2589, count = count or 5, link = LINEN_LINK, name = "Linen Cloth",
            classID = 7, bag = 0, slot = slot or 2 }
    end
    local function bindWorld()
        world()
        local w = mailPage()
        local timers = {}
        local cursor = nil
        local bags = { [0] = { size = 4, slots = {
            [1] = { id = 51002, count = 1 },
            [2] = { id = 2589, count = 5 },
        } } }
        local LINKS = { [51002] = PLATE_LINK, [2589] = LINEN_LINK }
        local NAMES = { [51002] = "Bound Plate", [2589] = "Linen Cloth" }
        override("C_Timer", { After = function(_, fn) timers[#timers + 1] = fn end })
        override("CursorHasItem", function() return cursor ~= nil end)
        override("ClearCursor", function() cursor = nil end)
        override("C_Container", {
            GetContainerNumSlots = function(b) return bags[b] and bags[b].size or 0 end,
            GetContainerNumFreeSlots = function() return 0, 0 end,
            GetContainerItemLink = function(b, s)
                local st = bags[b] and bags[b].slots[s]
                return st and LINKS[st.id] or nil
            end,
            GetContainerItemInfo = function(b, s)
                local st = bags[b] and bags[b].slots[s]
                if not st then return nil end
                return { itemID = st.id, stackCount = st.count, isLocked = false }
            end,
            PickupContainerItem = function(b, s)
                local st = bags[b] and bags[b].slots[s]
                if not st or cursor then return end
                cursor = { bag = b, slot = s, id = st.id, count = st.count }
            end,
            SplitContainerItem = function() end,
        })
        override("ClickSendMailItemButton", function(i)
            if not cursor or w.letter[i] then return end
            w.letter[i] = { id = cursor.id, count = cursor.count, name = NAMES[cursor.id] or "?" }
            bags[cursor.bag].slots[cursor.slot] = nil
            cursor = nil
        end)
        w.bags = bags
        w.pump = function(maxTicks)
            for _ = 1, (maxTicks or 80) do
                local fn = table.remove(timers, 1)
                if not fn then return end
                fn()
            end
        end
        return w
    end

    -- [21] acceptance 1: a saved `mail` override on a bound item is inert.
    world()
    do
        local w = bindWorld()
        local ns = loadFresh(files)
        me = "Nocturne"
        -- A save written BEFORE this fix: SetOverride refuses new ones below.
        ns.db.overrides = { [51002] = { verdict = "mail", to = "Brigid" } }
        local rows = rowsFor(ns, { boundPlate(1), linen(5) })
        local bound
        for _, r in ipairs(rows) do if r.entry and r.entry.itemID == 51002 then bound = r end end
        check("[21] a bound item with a mail override: keep, not mail",
            bound and bound.verdict == "keep", bound and tostring(bound.verdict))
        check("[21] ...the reason is the mailbox sentence, in the client's word",
            bound and bound.reason == "BoP - the mailbox refuses it", bound and tostring(bound.reason))
        check("[21] ...it carries no destination",
            bound and bound.to == nil and ns.Judge.DeliveryTo(bound) == nil, bound and tostring(bound.to))
        local mailRows = 0
        for _, r in ipairs(rows) do if r.verdict == "mail" then mailRows = mailRows + 1 end end
        check("[21] ...the mail count excludes it", mailRows == 0, mailRows)
        local to, items = ns.Judge:FirstDeliveryFrom(rows)
        check("[21] ...and the fill plan has nothing for it", to == nil and items == nil)
        -- The player's own button: no target, so nothing is attached.
        ns.Main.FillMail()
        w.pump()
        check("[21] ...Fill attaches nothing for the bound mail override",
            #w.letter == 0 and chatHas("Nothing to mail right now."), #w.letter)
    end

    -- [22] acceptance 2: the same for an `auction` override (a bound BoE cannot
    -- be posted either), and it says Soulbound because its bindType is 2.
    world()
    do
        local w = mailPage()
        local ns = loadFresh(files)
        me = "Nocturne"
        ns.db.roles = { bank = "Amelia" }           -- the AH route exists...
        ns.db.overrides = { [51002] = { verdict = "auction" } }
        local rows = rowsFor(ns, { boundPlate(2) })
        local row = rows[1]
        check("[22] a bound item with an auction override: keep, not auction",
            row and row.verdict == "keep", row and tostring(row.verdict))
        check("[22] ...a bound BoE says Soulbound, and why",
            row and row.reason == "Soulbound - the mailbox refuses it", row and tostring(row.reason))
        check("[22] ...and it has no destination",
            row and row.to == nil and ns.Judge.DeliveryTo(row) == nil, row and tostring(row.to))
    end

    -- [23] acceptance 3: SetOverride refuses at WRITE time, save untouched.
    world()
    do
        local ns = loadFresh(files)
        me = "Nocturne"
        rowsFor(ns, { boundPlate(1), linen(5) })
        local ok, why = ns.Judge:SetOverride(51002, "mail", "Brigid")
        check("[23] SetOverride refuses a mail override on a bound item",
            ok == false and why == "BoP - the mailbox refuses it", tostring(ok) .. " / " .. tostring(why))
        check("[23] ...and the save is untouched",
            ns.db.overrides == nil or ns.db.overrides[51002] == nil,
            ns.db.overrides and tostring(ns.db.overrides[51002]))
        local okA = ns.Judge:SetOverride(51002, "auction")
        check("[23] ...nor an auction override", okA == false, tostring(okA))
        local okD, whyD = ns.Judge:SetOverride(51002, "disenchant", "Brigid")
        check("[23] ...nor a 'disenchant for the enchanter' (a mail too)",
            okD == false and whyD == "BoP - the mailbox refuses it", tostring(whyD))
        local okHere = ns.Judge:SetOverride(51002, "disenchant")
        check("[23] ...but 'disenchant here' is fine (QM-092's route stays)",
            okHere == true and ns.db.overrides ~= nil and ns.db.overrides[51002] ~= nil, tostring(okHere))
    end

    -- [24] acceptance 4: an UNBOUND item is unchanged -- same row, same route,
    -- same delivery, and the delivery struct now carries `bound = nil`.
    world()
    do
        local ns = loadFresh(files)
        me = "Nocturne"
        rowsFor(ns, { linen(5) })
        local ok = ns.Judge:SetOverride(2589, "mail", "Brigid")
        local rows = rowsFor(ns, { linen(5) })
        local row = rows[1]
        check("[24] an unbound item still takes a mail override", ok == true)
        check("[24] ...and the row is unchanged: mail / You set this / Brigid",
            row and row.verdict == "mail" and row.reason == "You set this" and row.to == "Brigid",
            row and (tostring(row.verdict) .. " / " .. tostring(row.reason) .. " / " .. tostring(row.to)))
        check("[24] ...DeliveryTo still routes it", ns.Judge.DeliveryTo(row) == "Brigid")
        local to, items = ns.Judge:FirstDeliveryFrom(rows)
        check("[24] ...and the delivery carries the stack, with bound absent",
            to == "Brigid" and #items == 1 and items[1].itemID == 2589 and items[1].bound == nil,
            to and (#items .. " item(s)"))
    end

    -- [25] acceptance 5 + 6: a mixed pile sends the possible rows, refuses the
    -- bound one by name, and the run does not abort; /fac debug names the count.
    world()
    do
        local w = bindWorld()
        local ns = loadFresh(files)
        me = "Nocturne"
        local ok = ns.Mail:Fill({ to = "Brigid", items = {
            { link = PLATE_LINK, itemID = 51002, count = 1, bag = 0, slot = 1, bound = true, bindType = 1 },
            { link = LINEN_LINK, itemID = 2589, count = 5, bag = 0, slot = 2 },
        } })
        w.pump()
        check("[25] mixed fill: the run does not abort", ok == true, tostring(ok))
        check("[25] ...the unbound stack is attached",
            w.letter[1] ~= nil and w.letter[1].id == 2589 and w.letter[1].count == 5,
            w.letter[1] and tostring(w.letter[1].id))
        check("[25] ...the bound stack stays in the bag, never attached",
            w.letter[2] == nil and w.bags[0].slots[1] ~= nil)
        check("[25] ...the bound row is refused by NAME in chat",
            chatHas("soulbound item in the pile: Bound Plate"),
            table.concat(chat, " | "))
        check("[25] ...and the attempt records refusedBound=1",
            ns.Mail.lastFill.refusedBound == 1
            and ns.Mail.lastFill.boundWhy == "soulbound item in the pile: Bound Plate",
            tostring(ns.Mail.lastFill.refusedBound) .. " / " .. tostring(ns.Mail.lastFill.boundWhy))
        local text = ns.Debug.Build("mail")
        check("[25] /fac debug mail shows refusedBound=1 and the sentence",
            has(text, "refusedBound=1") and has(text, "soulbound item in the pile: Bound Plate"),
            text:match("bound%s*: ([^\n]*)"))
        local again = ns.Debug.Build("mail")
        local la = text:match("bound%s*: ([^\n]*)")
        local lb = again:match("bound%s*: ([^\n]*)")
        check("[25] ...read-only: the bound line is identical on a second dump",
            la ~= nil and la == lb, tostring(la) .. " | " .. tostring(lb))
    end

    -- [26] an ALL-bound delivery is refused with the named reason and the page is
    -- never touched (no recipient written into the Send Mail box).
    world()
    do
        local w = bindWorld()
        local ns = loadFresh(files)
        me = "Nocturne"
        local ok, why = ns.Mail:Fill({ to = "Brigid", items = {
            { link = PLATE_LINK, itemID = 51002, count = 1, bag = 0, slot = 1, bound = true, bindType = 1 },
        } })
        w.pump()
        check("[26] an all-bound delivery is refused, with the named reason",
            ok == false and why == "soulbound item in the pile: Bound Plate",
            tostring(ok) .. " / " .. tostring(why))
        check("[26] ...nothing is attached and the mail page was not written",
            #w.letter == 0 and _G.SendMailNameEditBox:GetText() == "",
            #w.letter .. " / " .. tostring(_G.SendMailNameEditBox:GetText()))
        check("[26] ...the attempt says why",
            ns.Mail.lastFill.refusedBound == 1
            and has(tostring(ns.Mail.lastFill.result), "nothing attached"),
            tostring(ns.Mail.lastFill.result))
    end

    -- [27] rule 5 backstops: the sent ledger's rule already skips a bound entry,
    -- and DeliveryTo refuses a bound row for every verdict (mail, auction, de).
    world()
    do
        local ns = loadFresh(files)
        me = "Nocturne"
        ns.db.sent = { [51002] = { to = "Nocturne", from = "Amelia", at = epoch, count = 1 } }
        local rows = rowsFor(ns, { boundPlate(1) })
        local row = rows[1]
        check("[27] a bound entry never reads 'Sent here by ...' (the ledger skips it)",
            row and row.reason == "BoP", row and tostring(row.reason))
        check("[27] DeliveryTo refuses a bound row whatever the verdict",
            ns.Judge.DeliveryTo({ verdict = "mail", to = "Brigid", entry = boundPlate(1) }) == nil
            and ns.Judge.DeliveryTo({ verdict = "auction", to = "Amelia", entry = boundPlate(1) }) == nil
            and ns.Judge.DeliveryTo({ verdict = "disenchant", to = "Brigid", entry = boundPlate(1) }) == nil)
        check("[27] ...while an unbound row still routes",
            ns.Judge.DeliveryTo({ verdict = "mail", to = "Brigid", entry = linen(5) }) == "Brigid")
    end

    -- [28] QM-117: FILL MAIL with nothing mailable. The item targets come from
    -- DeliveryTo rows only, so an empty bag used to hit "Nothing to mail right
    -- now." before the QM-019b gold path could run. (Numbering: [24] is taken by
    -- the unbound-override acceptance above; the card's spec called this block
    -- [24], the file had already reached [27].)
    --
    -- One fixture builder: empty bags, an optional bank alt, keep and purse.
    -- `pageOpts` is handed to mailPage() so a scenario can take the money field
    -- away (QM-118: a refused gold-only mail must still say so).
    local function goldOnlyWorld(bank, keep, purse, asBank, pageOpts)
        world()
        local w = mailPage(pageOpts)
        local ns = loadFresh(files)
        me = asBank and bank or "Nocturne"
        ns.db.roles = bank and { bank = bank } or {}
        ns.db.goldKeep = keep
        ns.db.goldKeepToon = nil
        if purse ~= nil then override("GetMoney", function() return purse end) end
        local rows = rowsFor(ns, {})          -- the bags hold nothing mailable
        return ns, w, rows
    end

    -- (a) 300g carried, 50g kept -> 250g rides a mail to the bank alt.
    do
        local ns, w, rows = goldOnlyWorld("Amelia", 500000, 3000000, false)
        check("[28] empty bags: the verdict list is empty", #rows == 0, #rows)
        ns.Main.FillMail()
        local name = _G.SendMailNameEditBox:GetText()
        check("[28] empty bags + bank alt + surplus: the mail is addressed to the bank alt",
            name == "Amelia", "got " .. tostring(name) .. ", want Amelia")
        check("[28] ...and the surplus is on it: 250g",
            w.pressSend().money == 2500000, "got " .. tostring(w.pressSend().money) .. ", want 2500000")
        check("[28] ...with no item attached", #w.letter == 0, #w.letter)
        check("[28] ...chat says the gold rides alone",
            chatHas("rides alone - no items, one Send covers the gold."),
            table.concat(chat, " | "))
        check("[28] ...and the attempt records a gold-only mail",
            ns.Mail.lastFill ~= nil and ns.Mail.lastFill.result == "gold-only mail (0 items)",
            ns.Mail.lastFill and tostring(ns.Mail.lastFill.result))
        -- QM-118: ONE press, ONE sentence about the money. `ApplyMoney` used to
        -- print "rides the same mail - one Send covers items and gold" over a
        -- mail with no items on it, and the gold-only branch then printed the
        -- true line -- two lines, the first one a lie.
        local rideLines, sameMail, aloneGold = 0, 0, 0
        for _, line in ipairs(chat) do
            if has(line, " rides ") then rideLines = rideLines + 1 end
            if has(line, "rides the same mail") then sameMail = sameMail + 1 end
            if has(line, "rides alone") then aloneGold = aloneGold + 1 end
        end
        check("[28] a gold-only mail says ONE thing", rideLines == 1, ("%d lines"):format(rideLines))
        check("[28] ...and it is the gold's own sentence, never the items'",
            sameMail == 0 and aloneGold == 1,
            ("same=%d alone=%d"):format(sameMail, aloneGold))
        out("      [28a] chat: " .. table.concat(chat, " | "))
    end

    -- (b) under the keep: the exact sentence, never the generic line.
    do
        local ns, w = goldOnlyWorld("Amelia", 500000, 100000, false)   -- 10g carried, keep 50g
        ns.Main.FillMail()
        check("[28] under the keep: nothing is filled and nothing is mailed",
            _G.SendMailNameEditBox:GetText() == "" and #w.letter == 0 and ns.Mail.lastFill == nil,
            tostring(_G.SendMailNameEditBox:GetText()) .. " / " .. tostring(ns.Mail.lastFill))
        check("[28] ...chat carries the keep sentence verbatim",
            chatHas("no surplus - you carry 10g, the keep is 50g - lower the keep to ride gold"),
            table.concat(chat, " | "))
        check("[28] ...never the generic line", not chatHas("Nothing to mail right now."),
            table.concat(chat, " | "))
        out("      [28b] chat: " .. table.concat(chat, " | "))
    end

    -- (c) no bank alt: the surplus is named, and the setting that fixes it.
    do
        local ns, w = goldOnlyWorld(nil, 500000, 3000000, false)
        ns.Main.FillMail()
        check("[28] no bank alt: nothing is filled",
            _G.SendMailNameEditBox:GetText() == "" and #w.letter == 0 and ns.Mail.lastFill == nil)
        check("[28] ...chat points at the setting that fixes it",
            chatHas("surplus 250g on you - set a bank alt in /fs to send it"),
            table.concat(chat, " | "))
        out("      [28c] chat: " .. table.concat(chat, " | "))
    end

    -- (d) on the bank alt itself (gold rule on): the friendly line, no mail.
    do
        local ns, w = goldOnlyWorld("Amelia", 500000, 3000000, true)
        ns.Main.FillMail()
        check("[28] on the bank alt: nothing is filled and nothing is mailed",
            _G.SendMailNameEditBox:GetText() == "" and #w.letter == 0 and ns.Mail.lastFill == nil)
        check("[28] ...chat is the bank line with the stash",
            chatHas("you are the bank - the stash stays here (300g)"), table.concat(chat, " | "))
        out("      [28d] chat: " .. table.concat(chat, " | "))
    end

    -- (e) the rule is off (no keep): the generic line, exactly once.
    do
        local ns, w = goldOnlyWorld("Amelia", nil, 3000000, false)
        ns.Main.FillMail()
        local said = 0
        for _, line in ipairs(chat) do
            if has(line, "Nothing to mail right now.") then said = said + 1 end
        end
        check("[28] feature off: the generic line exactly once", said == 1, said)
        check("[28] ...and nothing is filled",
            _G.SendMailNameEditBox:GetText() == "" and #w.letter == 0 and ns.Mail.lastFill == nil)
    end

    -- (f) the bank alt with the rule off is not nagged either: the generic line.
    do
        local ns, w = goldOnlyWorld("Amelia", 0, 3000000, true)
        ns.Main.FillMail()
        check("[28] the bank alt with no keep set reads the generic line",
            chatHas("Nothing to mail right now.") and not chatHas("you are the bank"),
            table.concat(chat, " | "))
    end

    -- (g) QM-118: the OTHER side of the same sentence -- an item mail that also
    -- carries gold must keep its one "rides the same mail" line, and must never
    -- claim "rides alone". (The [1]/[12] blocks keep passing; no block drove a
    -- Fill with both items and money before this one.)
    do
        local w = bindWorld()
        local ns = loadFresh(files)
        me = "Nocturne"
        local ok = ns.Mail:Fill({ to = "Brigid", items = { linen(5) }, money = 4200 })
        w.pump()
        local sameMail, aloneGold = 0, 0
        for _, line in ipairs(chat) do
            if has(line, "rides the same mail") then sameMail = sameMail + 1 end
            if has(line, "rides alone") then aloneGold = aloneGold + 1 end
        end
        check("[28] an item mail with gold: the stack is attached",
            ok == true and #w.letter == 1, tostring(ok) .. " / " .. #w.letter)
        check("[28] ...and the gold is on the same page: 42s",
            w.pressSend().money == 4200, w.pressSend().money)
        check("[28] ...chat says 'rides the same mail' exactly once, never 'rides alone'",
            sameMail == 1 and aloneGold == 0,
            ("same=%d alone=%d"):format(sameMail, aloneGold))
        out("      [28g] chat: " .. table.concat(chat, " | "))
    end

    -- (h) QM-118: gold-only with the money REFUSED. The failure line is not the
    -- success line: it must still print, exactly once, and the "rides the same
    -- mail" sentence must not appear at all. No money field on the page.
    do
        local ns, w = goldOnlyWorld("Amelia", 500000, 3000000, false,
            { noFrame = true, noSetter = true })
        ns.Main.FillMail()
        local said, sameMail = 0, false
        for _, line in ipairs(chat) do
            if has(line, "the money did not stick") then said = said + 1 end
            if has(line, "rides the same mail") then sameMail = true end
        end
        check("[28] money refused on a gold-only mail: the failure still says so, once",
            said == 1 and not sameMail, ("said=%d same=%s"):format(said, tostring(sameMail)))
        check("[28] ...and no gold is recorded as riding",
            ns.Mail.lastFill ~= nil and ns.Mail.lastFill.money == nil
            and ns.Mail.lastFill.result == "nothing to mail",
            ns.Mail.lastFill and (tostring(ns.Mail.lastFill.result)
                .. " money=" .. tostring(ns.Mail.lastFill.money)))
        out("      [28h] chat: " .. table.concat(chat, " | "))
    end

    -- ================================================================= 14
    -- QM-159: the player's rule -- conjured items are NEVER mailed. The gate is
    -- Mail:Fill's last line of defence (the verdict keeps its opinion), so this
    -- world is the same cut-down Fill model as [13], with bag 0 holding a proven
    -- conjured stack (slot 1), a normal stack (slot 2), and an item the client
    -- cannot name at all (slot 3: no link, no C_Item.GetItemInfo answer) -- the
    -- "cannot prove conjured" case, which must still mail.
    local WATER_LINK = "|cffffffff|Hitem:5350::::::::10:::::|h[Conjured Spring Water]|h|r"
    local CONJURED_SENTENCE = "conjured item in the pile: Conjured Spring Water"
        .. " - never mailed, it belongs to the caster's session"
    local function conjWorld()
        world()
        local w = mailPage()
        local timers = {}
        local cursor = nil
        local bags = { [0] = { size = 4, slots = {
            [1] = { id = 5350, count = 5 },     -- proven conjured
            [2] = { id = 2589, count = 5 },     -- a normal stack
            [3] = { id = 99001, count = 1 },    -- cold cache: the client cannot name it
        } } }
        local LINKS = { [5350] = WATER_LINK, [2589] = LINEN_LINK }
        local NAMES = { [5350] = "Conjured Spring Water", [2589] = "Linen Cloth" }
        override("C_Timer", { After = function(_, fn) timers[#timers + 1] = fn end })
        override("CursorHasItem", function() return cursor ~= nil end)
        override("ClearCursor", function() cursor = nil end)
        -- An empty C_Item: GetItemInfo answers nothing for 99001, so the gate has
        -- no name to prove -- exactly the nil case the rule must not refuse.
        override("C_Item", {})
        override("C_Container", {
            GetContainerNumSlots = function(b) return bags[b] and bags[b].size or 0 end,
            GetContainerNumFreeSlots = function() return 0, 0 end,
            GetContainerItemLink = function(b, s)
                local st = bags[b] and bags[b].slots[s]
                return st and LINKS[st.id] or nil
            end,
            GetContainerItemInfo = function(b, s)
                local st = bags[b] and bags[b].slots[s]
                if not st then return nil end
                return { itemID = st.id, stackCount = st.count, isLocked = false }
            end,
            PickupContainerItem = function(b, s)
                local st = bags[b] and bags[b].slots[s]
                if not st or cursor then return end
                cursor = { bag = b, slot = s, id = st.id, count = st.count }
            end,
            SplitContainerItem = function() end,
        })
        override("ClickSendMailItemButton", function(i)
            if not cursor or w.letter[i] then return end
            w.letter[i] = { id = cursor.id, count = cursor.count, name = NAMES[cursor.id] or "?" }
            bags[cursor.bag].slots[cursor.slot] = nil
            cursor = nil
        end)
        w.bags = bags
        w.pump = function(maxTicks)
            for _ = 1, (maxTicks or 80) do
                local fn = table.remove(timers, 1)
                if not fn then return end
                fn()
            end
        end
        return w
    end

    -- (a) + (b) one mixed pile: the conjured stack is left behind and named, the
    -- normal stack in the SAME batch still rides (no over-refusal).
    do
        local w = conjWorld()
        local ns = loadFresh(files)
        me = "Nocturne"
        local ok = ns.Mail:Fill({ to = "Brigid", items = {
            { link = WATER_LINK, itemID = 5350, count = 5, bag = 0, slot = 1 },
            { link = LINEN_LINK, itemID = 2589, count = 5, bag = 0, slot = 2 },
        } })
        w.pump()
        check("[29] a mixed fill does not abort on the conjured stack", ok == true, tostring(ok))
        check("[29] ...the normal stack in the same batch still mails",
            #w.letter == 1 and w.letter[1].id == 2589 and w.letter[1].count == 5,
            #w.letter .. " attached, first id=" .. tostring(w.letter[1] and w.letter[1].id))
        check("[29] ...the conjured stack is left in its bag slot, never attached",
            w.bags[0].slots[1] ~= nil and w.letter[2] == nil,
            tostring(w.bags[0].slots[1] and "still in bag" or "GONE"))
        check("[29] ...and chat says the refusal sentence at press time",
            chatHas(CONJURED_SENTENCE), table.concat(chat, " | "))
        check("[29] ...the attempt records refusedConjured=1 and its sentence",
            ns.Mail.lastFill.refusedConjured == 1 and ns.Mail.lastFill.conjuredWhy == CONJURED_SENTENCE,
            tostring(ns.Mail.lastFill.refusedConjured) .. " / " .. tostring(ns.Mail.lastFill.conjuredWhy))
        local text = ns.Debug.Build("mail")
        check("[29] /fac debug counts the session's conjured refusals (1)",
            has(text, "refusedConjured=1 this session"), text:match("conjured%s*: ([^\n]*)"))
        check("[29] ...and names the last sentence it refused",
            has(text, CONJURED_SENTENCE), text:match("conjured%s*: ([^\n]*)"))
        out("      [29ab] chat: " .. table.concat(chat, " | "))
    end

    -- (c) an item the client cannot name is NOT proven conjured -- it mails.
    world()
    do
        local w = conjWorld()
        local ns = loadFresh(files)
        me = "Nocturne"
        local ok = ns.Mail:Fill({ to = "Brigid", items = {
            { itemID = 99001, count = 1, bag = 0, slot = 3 },
        } })
        w.pump()
        check("[29] a nil-flag item (no name to prove) still mails",
            ok == true and #w.letter == 1 and w.letter[1].id == 99001,
            tostring(ok) .. " / " .. #w.letter .. " attached")
        check("[29] ...and no conjured refusal is recorded for it",
            ns.Mail.lastFill.refusedConjured == nil and ns.Mail.conjuredRefused == nil,
            tostring(ns.Mail.lastFill.refusedConjured) .. " / " .. tostring(ns.Mail.conjuredRefused))
    end

    -- (d') an ALL-conjured delivery is refused with the sentence and the page is
    -- never written; the session count still counts it.
    world()
    do
        local w = conjWorld()
        local ns = loadFresh(files)
        me = "Nocturne"
        local ok, why = ns.Mail:Fill({ to = "Brigid", items = {
            { link = WATER_LINK, itemID = 5350, count = 5, bag = 0, slot = 1 },
        } })
        w.pump()
        check("[29] an all-conjured delivery is refused with the sentence",
            ok == false and why == CONJURED_SENTENCE, tostring(ok) .. " / " .. tostring(why))
        check("[29] ...nothing is attached and the mail page was not written",
            #w.letter == 0 and _G.SendMailNameEditBox:GetText() == "",
            #w.letter .. " / " .. tostring(_G.SendMailNameEditBox:GetText()))
        check("[29] ...the attempt says why",
            ns.Mail.lastFill.refusedConjured == 1
            and has(tostring(ns.Mail.lastFill.result), "nothing attached"),
            tostring(ns.Mail.lastFill.result))
        check("[29] ...and the session count still counts it",
            ns.Mail.conjuredRefused == 1, tostring(ns.Mail.conjuredRefused))
        -- The count is the SESSION's: a later clean fill must not reset it.
        w.bags[0].slots[2] = { id = 2589, count = 5 }
        ns.Mail:Fill({ to = "Brigid", items = { linen(5, 2) } })
        w.pump()
        local text = ns.Debug.Build("mail")
        check("[29] ...and a later clean fill does not reset the session count",
            has(text, "refusedConjured=1 this session"), text:match("conjured%s*: ([^\n]*)"))
    end

    -- ================================================================ 12c
    -- QM-196: the DEMAND half. Brinwen's own STOCK floor (20 of 16971
    -- Clamlette Surprise) is a demand ON THE BANK ALT: Amelia's client mails the
    -- gap out of its own bag stacks. The field case was exactly this and FILL
    -- MAIL sent nothing, because a per-toon hold was display only.
    local function clam(count, slot)
        return { itemID = 16971, count = count or 1, link = "item:16971",
            name = "Clamlette Surprise", classID = 0, subclassID = 0, quality = 1,
            sellPrice = 6000, bag = 0, slot = slot or 1 }
    end
    local function verdictsOnly(rows)
        local out = {}
        for _, r in ipairs(rows) do out[#out + 1] = tostring(r.verdict) end
        return table.concat(out, ",")
    end
    local function mailRows(rows)
        local out = {}
        for _, r in ipairs(rows) do
            if type(r) == "table" and r.verdict == "mail" then out[#out + 1] = r end
        end
        return out
    end
    local function vendoredUnits(rows)
        local n = 0
        for _, r in ipairs(rows) do
            if type(r) == "table" and r.verdict == "vendor" then
                n = n + (tonumber(r.units) or tonumber(r.entry and r.entry.count) or 0)
            end
        end
        return n
    end
    local function brinwenBook()
        return { brinwen = { ["16971"] = { hold = 20, toon = "Brinwen" } } }
    end

    world()
    do
        local w = mailPage()
        local ns = loadFresh(files)
        ns.db.roles = { bank = "Amelia" }
        me = "Amelia"
        ns.Synd.Short = function() return {} end
        local heldCalls = 0
        ns.Synd.Held = function() heldCalls = heldCalls + 1 return 0 end
        local fills, delivered = 0, nil
        -- Mail:Fill is a METHOD (Mail:Fill(delivery)), so the delivery is the
        -- second argument -- capture whichever one is a table.
        ns.Mail.Fill = function(a, b)
            fills = fills + 1
            delivered = (type(b) == "table" and b) or (type(a) == "table" and a) or nil
            return true
        end
        -- the control: with NO per-toon floor these are exactly today's rows
        local control = rowsFor(ns, { clam(20, 1), clam(20, 2) })
        check("[45] control: no per-toon floor -> both stacks judge vendor",
            verdictsOnly(control) == "vendor,vendor", snap(control))
        check("[45] control: nothing names a mail target",
            ns.Judge:FirstDeliveryFrom(control) == nil, snap(control))
        -- the player's exact world
        ns.db.stock = brinwenBook()
        local rows = rowsFor(ns, { clam(20, 1), clam(20, 2) })
        local mail = mailRows(rows)
        check("[45] bank alt, floor 20, held 0: ONE mail row of 20 to Brinwen",
            #mail == 1 and mailedTo(rows, "Brinwen") == 20, snap(rows))
        check("[45] ...and the other stack keeps its verdict (20 units vendor)",
            vendoredUnits(rows) == 20, snap(rows))
        check("[45] ...the reason names both numbers and the destination",
            mail[1] and mail[1].reason == "Brinwen has 0, floor 20 - send 20",
            mail[1] and tostring(mail[1].reason))
        local to, items = ns.Judge:FirstDeliveryFrom(rows)
        check("[45] ...Fill stages exactly 20 units for Brinwen",
            to == "Brinwen" and staged(items) == 20,
            tostring(to) .. "/" .. tostring(staged(items)))
        check("[45] ...one held read for the one (toon, item)", heldCalls == 1, tostring(heldCalls))
        check("[45] ...the scan itself mails nothing (one click, one fill)", fills == 0, tostring(fills))
        check("[45] ...no second stock book and no order row",
            ns.db.stockCap == nil and ns.db.demand == nil
            and ns.db.stock.brinwen["16971"].order == nil,
            tostring(ns.db.stockCap) .. "/" .. tostring(ns.db.stock.brinwen["16971"].order))
        local dump = ns.Debug.Build()
        check("[45] /fac debug names the same gap",
            has(dump, "bank sends: 16971 Clamlette Surprise -> Brinwen floor 20, held 0, send 20"),
            dump:match("bank sends[^\n]*") or "<no line>")
        check("[45] ...and its mail line names Brinwen", has(dump, "to=Brinwen"),
            dump:match("mail      : ([^\n]*)") or "<no line>")
        check("[45] /fac debug's verdicts line carries the same gap",
            has(dump, "mail 20x 16971 Clamlette Surprise -> Brinwen [Brinwen has 0, floor 20 - send 20]"),
            dump:match("mail 20x[^\n]*") or "<no row>")
        -- the PLAYER path: one press of FILL MAIL stages one mail (MailTargets ->
        -- FillMail -> FirstDeliveryFrom -> Mail:Fill), not a scan-time send.
        ns.Main.FillMail()
        check("[45] FILL MAIL stages one mail to Brinwen with exactly 20 units",
            fills == 1 and delivered and delivered.to == "Brinwen"
            and staged(delivered.items) == 20,
            tostring(fills) .. "/" .. tostring(delivered and delivered.to)
            .. "/" .. tostring(delivered and staged(delivered.items)))
        -- the migration's "*" account row is NOT this toon's floor: it says 5,
        -- Brinwen's own row says 20, and 20 is what rides.
        ns.db.stock["*"] = { ["16971"] = { hold = 5 } }
        rows = rowsFor(ns, { clam(20, 1), clam(20, 2) })
        check("[45] the account row's hold never becomes the per-toon floor",
            mailedTo(rows, "Brinwen") == 20, snap(rows))
        -- the bank alt's OWN floor (stockux pins that Amelia can have one) is
        -- not a demand on itself: the reading of "demand" is one-directional.
        ns.db.stock.amelia = { ["16971"] = { hold = 20, toon = "Amelia" } }
        rows = rowsFor(ns, { clam(20, 1), clam(20, 2) })
        check("[45] the bank alt's own floor never mails to itself",
            mailedTo(rows, "Amelia") == 0 and #mailRows(rows) == 1, snap(rows))
    end

    -- [38] held 12: the gap is a SPLIT of one stack, never a whole one, and the
    -- units that stay keep their own verdict.
    world()
    do
        local w = mailPage()
        local ns = loadFresh(files)
        ns.db.roles = { bank = "Amelia" }
        me = "Amelia"
        ns.Synd.Short = function() return {} end
        ns.db.stock = brinwenBook()
        ns.Synd.Held = function() return 12 end
        local rows = rowsFor(ns, { clam(20, 1), clam(20, 2) })
        local mail = mailRows(rows)
        check("[46] held 12 against floor 20: exactly 8 rides",
            #mail == 1 and mailedTo(rows, "Brinwen") == 8, snap(rows))
        check("[46] ...off ONE 20-stack, split (the bag stack is still 20)",
            mail[1] and mail[1].parts and mail[1].parts[1]
            and mail[1].parts[1].count == 8 and mail[1].parts[1].entry.count == 20,
            mail[1] and tostring(mail[1].parts and mail[1].parts[1] and mail[1].parts[1].count))
        check("[46] ...and 32 units stay vendor (12 left + the untouched 20)",
            vendoredUnits(rows) == 32, snap(rows))
    end

    -- [39] held at or over the floor: nothing to send, nothing re-judged.
    world()
    do
        local w = mailPage()
        local ns = loadFresh(files)
        ns.db.roles = { bank = "Amelia" }
        me = "Amelia"
        ns.Synd.Short = function() return {} end
        ns.db.stock = brinwenBook()
        ns.Synd.Held = function() return 20 end
        local rows = rowsFor(ns, { clam(20, 1), clam(20, 2) })
        check("[47] held exactly the floor: no mail row, both stacks vendor",
            #mailRows(rows) == 0 and verdictsOnly(rows) == "vendor,vendor", snap(rows))
        ns.Synd.Held = function() return 34 end
        rows = rowsFor(ns, { clam(20, 1), clam(20, 2) })
        check("[47] held OVER the floor: still no mail row",
            #mailRows(rows) == 0 and verdictsOnly(rows) == "vendor,vendor", snap(rows))
    end

    -- [40] two toons, two floors: each gets its own gap out of the SAME stock,
    -- and no unit is counted twice.
    world()
    do
        local w = mailPage()
        local ns = loadFresh(files)
        ns.db.roles = { bank = "Amelia" }
        me = "Amelia"
        ns.Synd.Short = function() return {} end
        ns.db.stock = { brinwen = { ["16971"] = { hold = 20, toon = "Brinwen" } },
            nocturne = { ["16971"] = { hold = 12, toon = "Nocturne" } } }
        ns.Synd.Held = function(toon) return toon == "Brinwen" and 0 or 5 end
        local rows = rowsFor(ns, { clam(20, 1), clam(20, 2), clam(20, 3) })
        check("[48] each toon at its own gap: 20 to Brinwen, 7 to Nocturne",
            mailedTo(rows, "Brinwen") == 20 and mailedTo(rows, "Nocturne") == 7, snap(rows))
        check("[48] ...the shared stock is consumed once (33 units stay vendor)",
            vendoredUnits(rows) == 33, snap(rows))
    end

    -- [41] the soft dependency: an unanswerable "held" is NEVER a zero.
    world()
    do
        local w = mailPage()
        local ns = loadFresh(files)
        ns.db.roles = { bank = "Amelia" }
        me = "Amelia"
        ns.Synd.Short = function() return {} end
        ns.db.stock = brinwenBook()
        ns.Synd.Held = function() error("syndicator blew up") end
        local rows = rowsFor(ns, { clam(20, 1), clam(20, 2) })
        check("[49] Syndicator throws: no mail row, no fabricated shortfall",
            #mailRows(rows) == 0 and verdictsOnly(rows) == "vendor,vendor", snap(rows))
        local dump = ns.Debug.Build()
        check("[49] ...and /fac debug labels it held unknown",
            has(dump, "bank sends: none applied (Brinwen: floor 20, held unknown)"),
            dump:match("bank sends[^\n]*") or "<no line>")
        -- absent: the module answers no Held at all
        local kept = ns.Synd.Held
        ns.Synd.Held = nil
        local okAbs, rowsAbs = pcall(rowsFor, ns, { clam(20, 1), clam(20, 2) })
        check("[49] Syndicator absent: the scan still runs and sends nothing",
            okAbs == true and #mailRows(rowsAbs) == 0,
            okAbs and snap(rowsAbs) or tostring(rowsAbs))
        ns.Synd.Held = kept
    end

    -- [42] the mailbox's own gates still win: bound, quest, equipment-set and a
    -- player override are never demanded.
    world()
    do
        local w = mailPage()
        local ns = loadFresh(files)
        ns.db.roles = { bank = "Amelia" }
        me = "Amelia"
        ns.Synd.Short = function() return {} end
        ns.Synd.Held = function() return 0 end
        ns.Equip.SetName = function(id) return id == 16974 and "PVP" or nil end
        local bound = { itemID = 16972, count = 20, link = "item:16972", name = "Bound Clam",
            classID = 0, sellPrice = 6000, bag = 0, slot = 1, bound = true }
        local quest = { itemID = 16973, count = 20, link = "item:16973", name = "Quest Clam",
            classID = 0, sellPrice = 6000, bag = 0, slot = 2, quest = "item" }
        local setItem = { itemID = 16974, count = 20, link = "item:16974", name = "Set Clam",
            classID = 4, subclassID = 1, sellPrice = 6000, bag = 0, slot = 3 }
        ns.db.stock = { brinwen = {
            ["16972"] = { hold = 5, toon = "Brinwen" },
            ["16973"] = { hold = 5, toon = "Brinwen" },
            ["16974"] = { hold = 5, toon = "Brinwen" },
        } }
        local rows = rowsFor(ns, { bound, quest, setItem })
        check("[50] bound / quest / equipment-set stacks are never demanded",
            #mailRows(rows) == 0, snap(rows))
        ns.db.stock.brinwen["16971"] = { hold = 20, toon = "Brinwen" }
        check("[50] the player overrides the demanded item", ns.Judge:SetOverride(16971, "vendor") == true)
        rows = rowsFor(ns, { clam(20, 1) })
        -- QM-255 RE-AIMED this check (it pinned the old behaviour): a category is
        -- not a gate on the sender side -- the short toon's floor overrides it.
        check("[50] ...and a vendor call no longer vetoes the demand (QM-255)",
            #mailRows(rows) == 1 and mailedTo(rows, "Brinwen") == 20, snap(rows))
        ns.Judge:ClearOverride(16971)
    end

    -- [43] QM-199: an old everyone-floor on the same item is IGNORED -- the
    -- per-toon book answers, and nothing says "Everyone needs".
    world()
    do
        local w = mailPage()
        local ns = loadFresh(files)
        ns.db.roles = { bank = "Amelia" }
        me = "Amelia"
        ns.Synd.Short = function() return {} end
        ns.Synd.Held = function() return 0 end
        ns.db.stock = brinwenBook()
        ns.db.minPerToon = { [16971] = 20 }
        local rows = rowsFor(ns, { clam(20, 1), clam(20, 2) })
        check("[51] the retired everyone-floor is ignored where the per-toon book answers",
            #mailRows(rows) == 1
            and not has(tostring(rows[1] and rows[1].reason), "Everyone needs"), snap(rows))
    end

    -- [44] on any other toon this pass sends NOTHING: the same number there is
    -- QM-193's cap (destination) or QM-194's surplus rule (holder).
    world()
    do
        local w = mailPage()
        local ns = loadFresh(files)
        ns.db.roles = { bank = "Amelia" }
        me = "Brinwen"
        ns.Synd.Short = function() return {} end
        ns.Synd.Held = function() return 0 end
        ns.db.stock = brinwenBook()
        local rows = rowsFor(ns, { clam(20, 1) })
        check("[52] the toon playing its own floor gets no demand row",
            #mailRows(rows) == 0 and rows[1] and rows[1].verdict == "keep", snap(rows))
    end

    -- [53] the bank alt cannot fill the whole gap: it sends what it has and the
    -- row says so -- the destination stays short, nothing is invented.
    world()
    do
        local w = mailPage()
        local ns = loadFresh(files)
        ns.db.roles = { bank = "Amelia" }
        me = "Amelia"
        ns.Synd.Short = function() return {} end
        ns.db.stock = brinwenBook()
        ns.Synd.Held = function() return 0 end
        local rows = rowsFor(ns, { clam(12, 1) })
        local mail = mailRows(rows)
        check("[53] stock short of the gap: 12 rides and the row says so",
            #mail == 1 and mailedTo(rows, "Brinwen") == 12
            and mail[1].reason == "Brinwen has 0, floor 20 - send 12", snap(rows))
    end

    -- ================================================================ 13d
    -- QM-200: a `keep` override is a ROUTE veto ("never sell it, never route it
    -- away"), not a QUANTITY. Brinwen holds 20 + 12 Mageweave Bandage (8544)
    -- against her own STOCK floor of 20 and classified the item `keep` because
    -- the automatic verdict was `vendor`. Both rules still apply: the floor keeps
    -- 20 here, the 12 above it mail to the bank alt, and the row says so.
    local function bandage(count, slot, extra)
        local e = { itemID = 8544, count = count or 1, link = "item:8544",
            name = "Mageweave Bandage", classID = 0, subclassID = 0, quality = 1,
            sellPrice = 150, bag = 0, slot = slot or 1 }
        for k, v in pairs(extra or {}) do e[k] = v end
        return e
    end
    local function keptUnits(rows)
        local n = 0
        for _, r in ipairs(rows) do
            local k = tonumber(r.keepCount)
            if not k and r.verdict ~= "mail" then
                k = tonumber(r.entry and r.entry.count) or 0
            end
            n = n + (k or 0)
        end
        return n
    end

    -- (1) the player's own case: 32 held, floor 20, keep override.
    world()
    do
        local w = mailPage()
        local ns = loadFresh(files)
        ns.db.roles = { bank = "Amelia" }
        me = "Brinwen"
        ns.Synd.Short = function() return {} end
        local auto = rowsFor(ns, { bandage(32) })
        check("[54] the automatic verdict for 8544 is vendor (why he set keep)",
            auto[1] and auto[1].verdict == "vendor", snap(auto))
        check("[54] the player calls it keep", ns.Judge:SetOverride(8544, "keep") == true)
        -- (2) control: NO floor on this item -> keep the lot, exactly as 0.29.33
        -- answered. A second row carries its own floor on purpose: that is what
        -- makes the cap pass RUN, so "this row is still skipped" is a number a
        -- mutant can move (a bag the pass skips returns before the loop).
        ns.db.stock = { brinwen = { ["13931"] = { hold = 20, toon = "Brinwen" } } }
        local plain = rowsFor(ns, { bandage(32, 1), soup(10, 2) })
        local bRow = plain[1]
        check("[54] keep override with NO floor: the lot stays, nothing mails",
            bRow and bRow.verdict == "keep" and bRow.reason == "You set this"
            and bRow.sendCount == nil and bRow.to == nil
            and mailedTo(plain, "Amelia") == 0, snap(plain))
        check("[54] ...the cap pass still leaves that row alone (it is a skipped row)",
            ns.Judge.SkipCount() == 1, tostring(ns.Judge.SkipCount()))
        local plainDump = ns.Debug.Build()
        check("[54] .../fac debug adds no `own floors:` line and no mail row for it",
            not has(plainDump, "own floors") and not has(plainDump, "mail 32x 8544"),
            plainDump:match("own floors[^\n]*") or plainDump:match("mail [^\n]*") or "<no line>")
        -- (1) ...and with his floor the surplus ships
        ns.db.stock = { brinwen = { ["8544"] = { hold = 20, toon = "Brinwen" } } }
        local rows = rowsFor(ns, { bandage(32) })
        local row = rows[1]
        check("[55] floor 20 + 32 held: the straddling stack mails 12 and keeps 20",
            row and row.verdict == "mail" and row.sendCount == 12 and row.keepCount == 20
            and row.to == "Amelia", snap(rows))
        check("[55] ...and the row says both, in the player's own word",
            row and row.reason == "Mail 12 above your stock of 20 to Amelia (you set keep)",
            row and tostring(row.reason))
        local to, items = ns.Judge:FirstDeliveryFrom(rows)
        check("[55] ...FirstDeliveryFrom stages exactly the 12 for Amelia",
            to == "Amelia" and staged(items) == 12, tostring(to) .. "/" .. tostring(staged(items)))
        local dump = ns.Debug.Build()
        check("[55] .../fac debug prints the amended sentence on the row",
            has(dump, "mail 32x 8544 Mageweave Bandage -> Amelia [Mail 12 above your stock of 20 to Amelia (you set keep)]"),
            dump:match("mail [^\n]*") or "<no row>")
        check("[55] ...and the own-floors line names the same split",
            has(dump, "own floors: 8544 Mageweave Bandage held 32, keep 20, mail 12 to Amelia"),
            dump:match("own floors[^\n]*") or "<no line>")
        check("[55] ...the row the player owns is no longer counted as skipped",
            ns.Judge.SkipCount() == 0, tostring(ns.Judge.SkipCount()))
        -- his real bags: 12 in one stack, 20 in another
        rows = rowsFor(ns, { bandage(12, 1), bandage(20, 2) })
        check("[56] his real bags (12 + 20): 12 mail to Amelia, 20 stay",
            mailedTo(rows, "Amelia") == 12 and keptUnits(rows) == 20, snap(rows))
        check("[56] ...the stack under the floor says why it stays",
            rows[1] and rows[1].verdict == "keep"
            and rows[1].reason == "Keep 20 here (you set keep)",
            rows[1] and tostring(rows[1].reason))
    end

    -- (3) every other route override keeps the OLD answer: the floor does not
    -- lift a mail/vendor/auction call (QM-199's removal stands).
    world()
    do
        local w = mailPage()
        local ns = loadFresh(files)
        ns.db.roles = { bank = "Amelia" }
        me = "Brinwen"
        ns.Synd.Short = function() return {} end
        ns.db.stock = { brinwen = { ["8544"] = { hold = 20, toon = "Brinwen" } } }
        check("[57] the player calls it vendor", ns.Judge:SetOverride(8544, "vendor") == true)
        local rows = rowsFor(ns, { bandage(32) })
        check("[57] a VENDOR override with a floor is still skipped: no mail row",
            #rows == 1 and rows[1].verdict == "vendor" and rows[1].reason == "You set this"
            and rows[1].sendCount == nil and rows[1].keepCount == nil
            and ns.Judge:FirstDeliveryFrom(rows) == nil, snap(rows))
        check("[57] ...and it still counts as skipped", ns.Judge.SkipCount() == 1,
            tostring(ns.Judge.SkipCount()))
    end

    -- (4) the mailbox gate still outranks both: a bound stack never mails.
    world()
    do
        local w = mailPage()
        local ns = loadFresh(files)
        ns.db.roles = { bank = "Amelia" }
        me = "Brinwen"
        ns.Synd.Short = function() return {} end
        ns.db.stock = { brinwen = { ["8544"] = { hold = 20, toon = "Brinwen" } } }
        local bound = bandage(32, 1, { bound = true, bindType = 1 })
        check("[58] the player calls the bound stack keep",
            ns.Judge:SetOverride(8544, "keep") == true)
        local rows = rowsFor(ns, { bound })
        check("[58] a bound row with a floor and a keep override is still skipped",
            #rows == 1 and rows[1].verdict == "keep" and rows[1].reason == "You set this"
            and rows[1].sendCount == nil and ns.Judge:FirstDeliveryFrom(rows) == nil, snap(rows))
        check("[58] ...and /fac debug reports no floor acting on it",
            not has(ns.Debug.Build(), "own floors: 8544"),
            ns.Debug.Build():match("own floors[^\n]*") or "<no line>")
    end

    -- (5) the bank alt is the sink: its own floor never turns it into a mailer.
    world()
    do
        local w = mailPage()
        local ns = loadFresh(files)
        ns.db.roles = { bank = "Amelia" }
        me = "Amelia"
        ns.Synd.Short = function() return {} end
        ns.db.stock = { amelia = { ["8544"] = { hold = 20, toon = "Amelia" } } }
        check("[59] the bank alt calls it keep", ns.Judge:SetOverride(8544, "keep") == true)
        local rows = rowsFor(ns, { bandage(32) })
        check("[59] on the bank alt a keep override + floor keeps the lot: no mail",
            #rows == 1 and rows[1].verdict == "keep" and rows[1].reason == "You set this"
            and rows[1].sendCount == nil and ns.Judge:FirstDeliveryFrom(rows) == nil, snap(rows))
        check("[59] ...and no floor sentence is invented for the sink",
            not has(ns.Debug.Build(), "own floors: 8544"),
            ns.Debug.Build():match("own floors[^\n]*") or "<no line>")
    end

    -- ================================================================ 15
    -- QM-210: the player's rule reaches the DECISION. QM-159 refused a conjured
    -- stack inside Mail:Fill -- AFTER the row already said "mail 12 to Amelia"
    -- and the Send Mail page was opened. This block drives the production pass
    -- (Scan -> Verdict -> ApplyKeepCounts) and pins that nothing upstream builds
    -- that row at all: the verdict is keep, the cap pass skips it (and /fac
    -- debug counts it), no delivery is ever staged, an override cannot write one
    -- -- and the Fill gate's counter stays 0, which is the proof nothing was
    -- ATTEMPTED (a gate that fires would mean the row was built after all).
    local PLAIN_LINK = "|cffffffff|Hitem:5351::::::::10:::::|h[Spring Water]|h|r"
    -- A sell price and a stack above a floor ON PURPOSE: without the rule this
    -- fixture is vendor (or the floor's surplus), so a `keep` can only come from
    -- QM-210 and the control below proves the price rule still answers.
    local function conjWater(count, slot)
        return { itemID = 5350, count = count or 32, link = WATER_LINK,
            name = "Conjured Spring Water", classID = 0, subclassID = 0,
            quality = 1, sellPrice = 25, bag = 0, slot = slot or 1 }
    end
    local function plainWater(count, slot)
        return { itemID = 5351, count = count or 32, link = PLAIN_LINK,
            name = "Spring Water", classID = 0, subclassID = 0,
            quality = 1, sellPrice = 25, bag = 0, slot = slot or 1 }
    end

    -- (1) bags 32, floor 20: today that is a "mail 12 to Amelia" surplus row.
    world()
    do
        local w = mailPage()
        local ns = loadFresh(files)
        ns.db.roles = { bank = "Amelia" }
        me = "Brinwen"
        ns.Synd.Short = function() return {} end
        ns.db.stock = { brinwen = { ["5350"] = { hold = 20, toon = "Brinwen" } } }
        local rows = rowsFor(ns, { conjWater(32) })
        local row = rows[1]
        check("[60] a conjured stack over its floor is KEEP, never a surplus mail row",
            row and row.verdict == "keep" and row.reason == ns.Judge.CONJURED_KEEP_WHY,
            snap(rows))
        check("[60] ...the row carries no sendCount and no destination",
            row and row.sendCount == nil and row.keepCount == nil and row.to == nil,
            snap(rows))
        check("[60] ...the cap pass counts it as `conjured`, nothing else",
            ns.Judge.SkipCount() == 1 and ns.Judge.skipped.conjured == 1
            and ns.Judge.skipped.bound == 0 and ns.Judge.skipped.override == 0,
            ("total=%s conjured=%s bound=%s")
                :format(tostring(ns.Judge.SkipCount()), tostring(ns.Judge.skipped.conjured),
                    tostring(ns.Judge.skipped.bound)))
        check("[60] .../fac debug's skipped= counts the row (proof nothing was attempted)",
            has(ns.Debug.Build(), "skipped=1"), ns.Debug.Build():match("skipped=%d+") or "<no line>")
        check("[60] ...and no delivery is staged for it", ns.Judge:FirstDeliveryFrom(rows) == nil)
        -- the SECOND lock: a row judged before this rule existed (or a stale
        -- panel) carries verdict mail + a destination -- it still gets no delivery.
        local stale = { verdict = "mail", to = "Amelia", entry = conjWater(5), sendCount = 5 }
        check("[60] a stale mail row on a conjured stack has no delivery",
            ns.Judge.DeliveryTo(stale) == nil, tostring(ns.Judge.DeliveryTo(stale)))
        check("[60] ...and FirstDeliveryFrom stages nothing for it",
            ns.Judge:FirstDeliveryFrom({ stale }) == nil)
        -- the WRITE gate: mail / auction / a targeted disenchant all attach a
        -- letter, and each is refused with the sentence the row shows.
        local before = ns.Judge:OverrideCount()
        local okM, whyM = ns.Judge:SetOverride(5350, "mail", "Amelia")
        check("[60] a mail override on a conjured item is refused with the row's sentence",
            okM == false and whyM == ns.Judge.CONJURED_KEEP_WHY,
            tostring(okM) .. " / " .. tostring(whyM))
        local okA, whyA = ns.Judge:SetOverride(5350, "auction")
        local okD, whyD = ns.Judge:SetOverride(5350, "disenchant", "Amelia")
        check("[60] ...auction and a targeted disenchant are refused too",
            okA == false and whyA == ns.Judge.CONJURED_KEEP_WHY
            and okD == false and whyD == ns.Judge.CONJURED_KEEP_WHY,
            tostring(okA) .. "/" .. tostring(whyA) .. " " .. tostring(okD) .. "/" .. tostring(whyD))
        check("[60] ...and nothing was written to the save",
            ns.Judge:OverrideCount() == before
            and (type(ns.db.overrides) ~= "table" or type(ns.db.overrides[5350]) ~= "table"),
            tostring(ns.Judge:OverrideCount()) .. " / " .. type(ns.db.overrides and ns.db.overrides[5350]))
        -- keep / vendor are never letters: they stay writable (the card's scope)
        check("[60] ...while a keep call is still accepted",
            ns.Judge:SetOverride(5350, "keep") == true)
        ns.Judge:ClearOverride(5350)
        out("      [60] chat: " .. table.concat(chat, " | "))
    end

    -- (2) no floor, no override: still keep -- and the CONTROL proves the rule
    -- is what answered (the same fixture renamed routes by price instead).
    world()
    do
        local w = mailPage()
        local ns = loadFresh(files)
        ns.db.roles = { bank = "Amelia" }
        me = "Brinwen"
        ns.Synd.Short = function() return {} end
        ns.db.stock = nil
        local rows = rowsFor(ns, { conjWater(32) })
        check("[61] with no floor at all a conjured stack is still keep (never vendor)",
            rows[1] and rows[1].verdict == "keep"
            and rows[1].reason == ns.Judge.CONJURED_KEEP_WHY, snap(rows))
        rows = rowsFor(ns, { plainWater(32) })
        check("[61] control: the same stack renamed routes by price, not keep",
            rows[1] and rows[1].verdict ~= "keep" and rows[1].verdict ~= "mail", snap(rows))
        -- (3) ...and over the SAME floor the control still mails exactly as today
        ns.db.stock = { brinwen = { ["5351"] = { hold = 20, toon = "Brinwen" } } }
        rows = rowsFor(ns, { plainWater(32) })
        check("[61] control over floor 20: `Spring Water` mails 12 to Amelia as today",
            rows[1] and rows[1].verdict == "mail" and rows[1].sendCount == 12
            and rows[1].to == "Amelia", snap(rows))
        check("[61] ...and the cap pass counted no conjured skip for it",
            ns.Judge.SkipCount() == 0 and ns.Judge.skipped.conjured == 0,
            tostring(ns.Judge.skipped.conjured))
        -- (4) an unreadable name is NOT proof: the client's GetItemInfo answers
        -- nil and the row routes as it does today (never refuse on a guess).
        override("C_Item", { GetItemInfo = function() return nil end })
        ns.db.stock = { brinwen = { ["99001"] = { hold = 20, toon = "Brinwen" } } }
        local cold = { itemID = 99001, count = 32, classID = 0, sellPrice = 25, bag = 0, slot = 1 }
        rows = rowsFor(ns, { cold })
        check("[61] an unreadable name is not proof: the row mails 12 as today",
            rows[1] and rows[1].verdict == "mail" and rows[1].sendCount == 12, snap(rows))
        check("[61] ...and IsConjured answered nil for it", ns.Mail:IsConjured(cold) == nil,
            tostring(ns.Mail:IsConjured(cold)))
        out("      [61] chat: " .. table.concat(chat, " | "))
    end

    -- (5) the whole point: a FULL Fill of a mixed pile that contains a conjured
    -- stack never reaches QM-159's gate. The counter staying 0 is the assertion
    -- that says "not attempted" -- the Fill carried the normal stack and nothing
    -- in that attempt ever met a conjured item.
    world()
    do
        local w = conjWorld()
        local ns = loadFresh(files)
        ns.db.roles = { bank = "Amelia" }
        me = "Nocturne"
        ns.Synd.Short = function() return {} end
        -- the water is 5 held against a floor of 1: TODAY that is a 4-unit
        -- surplus mail row off bag slot 1, i.e. it would ride the Fill.
        ns.db.stock = { nocturne = { ["5350"] = { hold = 1, toon = "Nocturne" } } }
        local rows = rowsFor(ns, { conjWater(5, 1), linen(5, 2) })
        local to, items = ns.Judge:FirstDeliveryFrom(rows)
        local stagedIDs = {}
        for _, it in ipairs(type(items) == "table" and items or {}) do
            stagedIDs[#stagedIDs + 1] = tostring(it.itemID) .. "x" .. tostring(it.count)
        end
        check("[62] the mixed pile stages ONLY the linen for Amelia",
            to == "Amelia" and #(items or {}) == 1 and items[1].itemID == 2589,
            tostring(to) .. " / " .. table.concat(stagedIDs, ","))
        local okFill = ns.Mail:Fill({ to = to, items = items })
        w.pump()
        check("[62] the Fill carries the normal stack",
            okFill == true and #w.letter == 1 and w.letter[1].id == 2589,
            tostring(okFill) .. " / " .. #w.letter)
        check("[62] ...and the conjured counter stayed 0: the row never reached the gate",
            ns.Mail.conjuredRefused == nil, tostring(ns.Mail.conjuredRefused))
        check("[62] ...nothing printed a conjured refusal", not chatHas("conjured"),
            table.concat(chat, " | "))
        check("[62] ...the conjured stack is still in its bag slot", w.bags[0].slots[1] ~= nil,
            tostring(w.bags[0].slots[1]))
        -- The mail block is only drawn for the `mail` argument (WantsMail), the
        -- demand/skipped line only in the full dump: read each once.
        local dump, mailText = ns.Debug.Build(), ns.Debug.Build("mail")
        check("[62] /fac debug: refusedConjured=0 this session AND skipped= counts the row",
            has(mailText, "refusedConjured=0 this session") and has(dump, "skipped=1"),
            (mailText:match("conjured%s*: ([^\n]*)") or "<none>")
            .. " | " .. (dump:match("skipped=%d+") or "<none>"))
        out("      [62] chat: " .. table.concat(chat, " | "))
    end

    -- ================================================================ 16
    -- QM-255: the player's rule, verbatim -- "a character being short on an item
    -- the bank alt holds should ALWAYS override any other category this item
    -- belongs to". The demand pass used to skip every row whose verdict was
    -- mail/auction/disenchant AND every row the player had called keep/vendor/
    -- auction/bank/look, so a PRICED trade good -- which Judge always routes
    -- `auction` -- could never fill anybody's floor. The live case: Nocturne's
    -- STOCK floor 20 of a reagent held 0, Amelia holding 20 + 12 judged `auction`,
    -- and FILL MAIL staging nothing.
    --
    -- A trade good (classID 7) is the smallest honest fixture for it: no price
    -- stub is involved, Judge's own route answers `auction`, and on the bank alt
    -- `AuctionDestination()` answers nil -- so the row carries `to = nil` and the
    -- old gate blocked it on the verdict alone.
    local function trade(count, slot)
        return { itemID = 51001, count = count or 1, link = "item:51001",
            name = "Linen Cloth", classID = 7, bag = 0, slot = slot or 1 }
    end
    local function nocturneCloth()
        return { nocturne = { ["51001"] = { hold = 20, toon = "Nocturne" } } }
    end

    -- (a) the live case, plus the numbers the row must carry.
    world()
    do
        local w = mailPage()
        local ns = loadFresh(files)
        ns.db.roles = { bank = "Amelia" }
        me = "Amelia"
        ns.Synd.Short = function() return {} end
        local heldCalls = 0
        ns.Synd.Held = function() heldCalls = heldCalls + 1 return 0 end
        -- control: the automatic route for a reagent on the bank alt is `auction`
        -- with NO destination -- that is the row the old gate refused.
        local auto = rowsFor(ns, { trade(20, 1) })
        check("[63] control: a trade good on the bank alt is `auction` with no destination",
            auto[1] and auto[1].verdict == "auction" and auto[1].to == nil, snap(auto))
        -- with a short toon's floor the same stack is the demand row
        ns.db.stock = nocturneCloth()
        local rows = rowsFor(ns, { trade(20, 1), trade(12, 2) })
        local mail = mailRows(rows)
        check("[63] (a) a priced stack becomes the demand row",
            #mail == 1 and mailedTo(rows, "Nocturne") == 20
            and mail[1].to == "Nocturne", snap(rows))
        check("[63] (a) ...and its reason is CapWord's own sentence",
            mail[1] and mail[1].reason == "Nocturne has 0, floor 20 - send 20",
            mail[1] and tostring(mail[1].reason))
        check("[63] (a) ...the rest of the pile keeps its auction verdict",
            #rows == 2 and rows[1].verdict == "auction"
            and tonumber(rows[1].units or rows[1].entry.count) == 12, snap(rows))
        local to, items = ns.Judge:FirstDeliveryFrom(rows)
        check("[63] (a) FirstDeliveryFrom stages the 20 for Nocturne",
            to == "Nocturne" and staged(items) == 20,
            tostring(to) .. "/" .. tostring(staged(items)))
        check("[63] (g) one Held read for the one (toon, item)", heldCalls == 1,
            tostring(heldCalls))
    end

    -- (a2) the change is the SENDER's: on any other toon the same trade good
    -- still rides to the bank alt and the demand pass never runs there, so a
    -- stack can never be mailed twice.
    world()
    do
        local w = mailPage()
        local ns = loadFresh(files)
        ns.db.roles = { bank = "Amelia" }
        me = "Nocturne"
        ns.Synd.Short = function() return {} end
        ns.Synd.Held = function() return 0 end
        -- her floor is on ANOTHER item on purpose: her own cap must not decide
        -- this row (QM-194 keeps its own behaviour, and that is not this card).
        ns.db.stock = { nocturne = { ["51003"] = { hold = 20, toon = "Nocturne" } } }
        local rows = rowsFor(ns, { trade(20, 1) })
        local to, items = ns.Judge:FirstDeliveryFrom(rows)
        check("[63] (a2) off the bank alt the same stack rides to Amelia, once",
            #rows == 1 and rows[1].verdict == "auction" and rows[1].to == "Amelia"
            and to == "Amelia" and staged(items) == 20, snap(rows))
    end

    -- (b) a CATEGORY never blocks: keep, vendor, then the category's own auction
    -- call -- the same single stack answers the floor every time.
    world()
    do
        local w = mailPage()
        local ns = loadFresh(files)
        ns.db.roles = { bank = "Amelia" }
        me = "Amelia"
        ns.Synd.Short = function() return {} end
        ns.Synd.Held = function() return 0 end
        ns.db.stock = nocturneCloth()
        check("[63] (b) the player calls the reagent keep",
            ns.Judge:SetOverride(51001, "keep") == true)
        local rows = rowsFor(ns, { trade(20, 1) })
        check("[63] (b) a `keep` call on the bank alt does not veto the demand",
            #mailRows(rows) == 1 and mailedTo(rows, "Nocturne") == 20, snap(rows))
        ns.Judge:ClearOverride(51001)
        check("[63] (b) ...the player calls it vendor",
            ns.Judge:SetOverride(51001, "vendor") == true)
        rows = rowsFor(ns, { trade(20, 1) })
        check("[63] (b) a `vendor` call does not veto the demand either",
            #mailRows(rows) == 1 and mailedTo(rows, "Nocturne") == 20, snap(rows))
        ns.Judge:ClearOverride(51001)
        check("[63] (b) ...and the category's own auction call answers the same",
            ns.Judge:SetOverride(51001, "auction") == true)
        rows = rowsFor(ns, { trade(20, 1) })
        check("[63] (b) an `auction` call does not veto the demand",
            #mailRows(rows) == 1 and mailedTo(rows, "Nocturne") == 20, snap(rows))
        ns.Judge:ClearOverride(51001)
    end

    -- (c) a RECIPIENT is not a category: a mail call naming another toon owns
    -- the stack and the demand takes nothing when it is the only stack.
    world()
    do
        local w = mailPage()
        local ns = loadFresh(files)
        ns.db.roles = { bank = "Amelia" }
        me = "Amelia"
        ns.Synd.Short = function() return {} end
        ns.Synd.Held = function() return 0 end
        ns.db.stock = nocturneCloth()
        check("[63] (c) the bank alt mails the reagent to Brigid",
            ns.Judge:SetOverride(51001, "mail", "Brigid") == true)
        local rows = rowsFor(ns, { trade(20, 1) })
        local mail = mailRows(rows)
        check("[63] (c) a named recipient owns the stack: no demand row for Nocturne",
            #mail == 1 and mail[1].to == "Brigid" and mailedTo(rows, "Nocturne") == 0,
            snap(rows))
        check("[63] (c) ...and the one click goes to Brigid",
            ns.Judge:FirstDeliveryFrom(rows) == "Brigid",
            tostring(ns.Judge:FirstDeliveryFrom(rows)))
    end

    -- (d) a straddling stack: 20 in the bag, 5 held, floor 20 -> 15 rides and the
    -- row keeps its own auction verdict with `units` = what is left.
    world()
    do
        local w = mailPage()
        local ns = loadFresh(files)
        ns.db.roles = { bank = "Amelia" }
        me = "Amelia"
        ns.Synd.Short = function() return {} end
        ns.Synd.Held = function() return 5 end
        ns.db.stock = nocturneCloth()
        local rows = rowsFor(ns, { trade(20, 1) })
        local mail = mailRows(rows)
        check("[63] (d) a straddling stack mails 15 and keeps 5 under `auction`",
            #mail == 1 and mailedTo(rows, "Nocturne") == 15
            and #rows == 2 and rows[1].verdict == "auction"
            and tonumber(rows[1].units) == 5, snap(rows))
        check("[63] (d) ...and the reason quotes the held number",
            mail[1] and mail[1].reason == "Nocturne has 5, floor 20 - send 15",
            mail[1] and tostring(mail[1].reason))
    end

    -- (e) the mailbox's physical gates are untouched: a set item, a conjured
    -- stack, a soulbound one and a quest item are never claimed by a floor. The
    -- player's ruling of 2026-12-17 makes conjured and set items the same kind
    -- of never-send as soulbound.
    world()
    do
        local w = mailPage()
        local ns = loadFresh(files)
        ns.db.roles = { bank = "Amelia" }
        me = "Amelia"
        ns.Synd.Short = function() return {} end
        ns.Synd.Held = function() return 0 end
        ns.Equip.SetName = function(id) return id == 51004 and "PVP" or nil end
        local bound = trade(20, 1); bound.itemID, bound.bound = 51002, true
        local quest = trade(20, 2); quest.itemID, quest.quest = 51003, "item"
        local setItem = trade(20, 3); setItem.itemID, setItem.classID = 51004, 4
        local conjured = { itemID = 51005, count = 20, link = "item:51005",
            name = "Conjured Spring Water", classID = 0, bag = 0, slot = 4 }
        ns.db.stock = { nocturne = {
            ["51002"] = { hold = 20, toon = "Nocturne" },
            ["51003"] = { hold = 20, toon = "Nocturne" },
            ["51004"] = { hold = 20, toon = "Nocturne" },
            ["51005"] = { hold = 20, toon = "Nocturne" },
        } }
        local rows = rowsFor(ns, { bound, quest, setItem, conjured })
        check("[63] (e) bound / quest / equipment-set / conjured are never claimed",
            #mailRows(rows) == 0 and mailedTo(rows, "Nocturne") == 0, snap(rows))
        check("[63] (e) ...and none of them staged a delivery",
            ns.Judge:FirstDeliveryFrom(rows) == nil, snap(rows))
    end

    -- (f) the player's QUANTITY on the sink still owns the stack: "Keep 20 here
    -- (bank alt)" is a number he set, not a category.
    world()
    do
        local w = mailPage()
        local ns = loadFresh(files)
        ns.db.roles = { bank = "Amelia" }
        me = "Amelia"
        ns.Synd.Short = function() return {} end
        ns.Synd.Held = function() return 0 end
        ns.db.stock = nocturneCloth()
        ns.db.keepCounts = { [51001] = 20 }
        local rows = rowsFor(ns, { trade(20, 1) })
        check("[63] (f) the bank alt's own `Keep 20 here (bank alt)` row keeps its claim",
            #mailRows(rows) == 0 and rows[1] and rows[1].verdict == "keep"
            and rows[1].reason == "Keep 20 here (bank alt)"
            and rows[1].sinkKeep == true, snap(rows))
    end

    -- ================================================================ 17
    -- QM-257: the HOLDER side. The player's sentence has three legs -- "whatever
    -- is a stock surplus they have, things to sell on the AH, things other toons
    -- need but they don't" -- and only the first two existed: QM-194 mails a
    -- toon's surplus above its OWN floor, QM-255 has the bank alt send a short
    -- toon's gap back out, and nothing on a normal toon's side ever read ANOTHER
    -- toon's floor. Brinwen holding 200 with Nocturne 20 short mailed nothing.
    --
    -- The fixture is a vendorable consumable (Clamlette Surprise, classID 0, no
    -- AH price in this world), so on a non-bank toon the row is `vendor` with no
    -- destination -- exactly the pile the demand now claims. (A trade good would
    -- already ride to the bank alt as `auction`, which is QM-029's route and not
    -- this card's.)
    local function nocturneClam(hold)
        return { nocturne = { ["16971"] = { hold = hold or 20, toon = "Nocturne" } } }
    end
    -- one short toon's held count, keyed by the demand row's own key
    local function heldFor(book)
        return function(toon, id)
            local rec = type(book) == "table" and book[tostring(toon):lower()]
            local row = type(rec) == "table" and rec[tostring(id)]
            return row and tonumber(row.held) or 0
        end
    end
    -- The pass's own record, read without assuming the module HAS the function:
    -- on a tree that does not implement the holder leg yet this answers -1, so
    -- the check FAILS BY NAME instead of dying on a nil field (a RUN error is
    -- not scoreable evidence).
    local function holderRows(ns)
        local f = ns.Judge.HolderDemandPass
        if type(f) ~= "function" then return -1 end
        local ok, pass = pcall(f)
        if not ok or type(pass) ~= "table" then return -1 end
        return tonumber(pass.rows) or 0
    end
    local function holderPassOf(ns)
        local f = ns.Judge.HolderDemandPass
        if type(f) ~= "function" then return {} end
        local ok, pass = pcall(f)
        return (ok and type(pass) == "table") and pass or {}
    end

    -- (control) nobody short -> the pile is exactly what it always was.
    world()
    do
        local w = mailPage()
        local ns = loadFresh(files)
        ns.db.roles = { bank = "Amelia" }
        me = "Brinwen"
        ns.Synd.Short = function() return {} end
        ns.Synd.Held = function() return 0 end
        local rows = rowsFor(ns, { clam(200, 1) })
        check("[64] control: with nobody short the pile keeps its vendor verdict",
            verdictsOnly(rows) == "vendor" and mailedTo(rows, "Amelia") == 0,
            snap(rows))
        check("[64] control: ...and the pass reports no row",
            holderRows(ns) == 0, tostring(holderRows(ns)))
    end

    -- (a) the report's own case: 200 held, no own floor, Nocturne 20 short ->
    -- ONE mail row to the bank alt carrying exactly the gap, not the stack.
    world()
    do
        local w = mailPage()
        local ns = loadFresh(files)
        ns.db.roles = { bank = "Amelia" }
        me = "Brinwen"
        ns.Synd.Short = function() return {} end
        -- No work, no reads: the book below floors an item this toon does NOT
        -- hold, so the pass must not even ask Syndicator about holdings.
        local asked = {}
        local read = heldFor({ nocturne = { ["16973"] = { held = 0 } } })
        ns.Synd.Held = function(toon, id)
            asked[tostring(toon):lower() .. ":" .. tostring(id)] = true
            return read(toon, id)
        end
        ns.db.stock = { nocturne = { ["16973"] = { hold = 20, toon = "Nocturne" } } }
        local rows = rowsFor(ns, { clam(200, 1) })
        check("[64] control: a floor on an item the bags lack costs no Syndicator read",
            next(asked) == nil and verdictsOnly(rows) == "vendor"
            and holderRows(ns) == 0, snap(rows) .. " asked=" .. tostring(next(asked)))
    end

    -- (a) the report's own case: 200 held, no own floor, Nocturne 20 short ->
    -- ONE mail row to the bank alt carrying exactly the gap, not the stack.
    world()
    do
        local w = mailPage()
        local ns = loadFresh(files)
        ns.db.roles = { bank = "Amelia" }
        me = "Brinwen"
        ns.Synd.Short = function() return {} end
        local read = heldFor({ nocturne = { ["16971"] = { held = 0 } } })
        ns.Synd.Held = read
        ns.db.stock = nocturneClam(20)
        local rows = rowsFor(ns, { clam(200, 1) })
        local mail = mailRows(rows)
        check("[64] (a) Brinwen holds 200, floor 0, Nocturne's gap 20 -> ONE mail row of 20",
            #mail == 1 and mail[1].to == "Amelia" and mailedTo(rows, "Amelia") == 20
            and mail[1] ~= nil and tonumber(mail[1].sendCount) == 20, snap(rows))
        check("[64] (a) ...the stack straddles: 20 rides and 180 stay",
            mail[1] ~= nil and tonumber(mail[1].keepCount) == 180, snap(rows))
        check("[64] (a) ...and its reason is HolderWord's own sentence",
            mail[1] ~= nil and mail[1].reason
            == "Nocturne has 0, floor 20 - send 20 to the bank alt",
            mail[1] and tostring(mail[1].reason))
        local to, items = ns.Judge:FirstDeliveryFrom(rows)
        check("[64] (a) FirstDeliveryFrom stages exactly 20 for Amelia",
            to == "Amelia" and staged(items) == 20,
            tostring(to) .. "/" .. tostring(staged(items)))
        -- (g) /fac debug: the dump's own row line prints the row's sentence, so
        -- the number the player reads there is the number the row carries. The
        -- dump never scans -- it reads Judge.last, the table this pass rewrote.
        local text = ns.Debug.Build()
        local shown = text:match("send %d+ to the bank alt")
        check("[64] (g) /fac debug names the same number the row carries",
            mail[1] ~= nil and mail[1].reason ~= nil and has(text, mail[1].reason)
            and shown == ("send %s to the bank alt"):format(tostring(mail[1].sendCount)),
            shown or "<no holder line>")
    end

    -- (a2) a stack SMALLER than the gap goes whole: sendCount = the stack,
    -- keepCount = nil (no split, nothing left behind under the old verdict).
    world()
    do
        local w = mailPage()
        local ns = loadFresh(files)
        ns.db.roles = { bank = "Amelia" }
        me = "Brinwen"
        ns.Synd.Short = function() return {} end
        ns.Synd.Held = heldFor({ nocturne = { ["16971"] = { held = 0 } } })
        ns.db.stock = nocturneClam(40)
        local rows = rowsFor(ns, { clam(12, 1) })
        local mail = mailRows(rows)
        check("[64] (a2) a 12 stack against a gap of 40 goes whole",
            #mail == 1 and mailedTo(rows, "Amelia") == 12
            and mail[1] ~= nil and tonumber(mail[1].sendCount) == 12
            and mail[1].keepCount == nil, snap(rows))
    end

    -- (a3) the amount is the TOTAL remaining gap across every short toon, and
    -- the sentence names the biggest one plus the count of the others.
    world()
    do
        local w = mailPage()
        local ns = loadFresh(files)
        ns.db.roles = { bank = "Amelia" }
        me = "Brinwen"
        ns.Synd.Short = function() return {} end
        ns.Synd.Held = heldFor({ brigid = { ["16971"] = { held = 0 } },
            nocturne = { ["16971"] = { held = 0 } } })
        ns.db.stock = {
            brigid = { ["16971"] = { hold = 30, toon = "Brigid" } },
            nocturne = { ["16971"] = { hold = 20, toon = "Nocturne" } },
        }
        local rows = rowsFor(ns, { clam(200, 1) })
        local mail = mailRows(rows)
        check("[64] (a3) two short toons: 30 + 20 = 50 units ride, not 200",
            #mail == 1 and mailedTo(rows, "Amelia") == 50, snap(rows))
        check("[64] (a3) ...and the reason names the biggest gap and the rest",
            mail[1] ~= nil and mail[1].reason
            == "Brigid has 0, floor 30 (+1 more) - send 50 to the bank alt",
            mail[1] and tostring(mail[1].reason))
    end

    -- (b) a toon with her OWN floor mails 150, not 200: QM-194's row already
    -- carries the surplus above the floor, so the demand pass must add nothing
    -- (a second row here would be the double-send this card exists to avoid).
    world()
    do
        local w = mailPage()
        local ns = loadFresh(files)
        ns.db.roles = { bank = "Amelia" }
        me = "Brinwen"
        ns.Synd.Short = function() return {} end
        ns.Synd.Held = heldFor({ nocturne = { ["16971"] = { held = 0 } } })
        ns.db.stock = {
            brinwen = { ["16971"] = { hold = 50, toon = "Brinwen" } },
            nocturne = { ["16971"] = { hold = 300, toon = "Nocturne" } },
        }
        local rows = rowsFor(ns, { clam(200, 1) })
        check("[64] (b) 200 held, floor 50, gap 300 -> 150 rides (the surplus, once)",
            mailedTo(rows, "Amelia") == 150, snap(rows))
        check("[64] (b) ...and it is QM-194's row, not a second demand row",
            #mailRows(rows) == 1 and holderRows(ns) == 0, snap(rows))
        check("[64] (b) ...the floor's own 50 stay in the bags",
            tonumber(rows[1] and rows[1].keepCount) == 50, snap(rows))
    end

    -- (b2) the floor term, where it is OBSERVABLE: QM-194 does not cap a row the
    -- player classified (`vendor`), so this pass is the only one that can send it
    -- -- and it must send the surplus ABOVE the floor (150), never the stock.
    world()
    do
        local w = mailPage()
        local ns = loadFresh(files)
        ns.db.roles = { bank = "Amelia" }
        me = "Brinwen"
        ns.Synd.Short = function() return {} end
        ns.Synd.Held = heldFor({ nocturne = { ["16971"] = { held = 0 } } })
        ns.db.stock = {
            brinwen = { ["16971"] = { hold = 50, toon = "Brinwen" } },
            nocturne = { ["16971"] = { hold = 300, toon = "Nocturne" } },
        }
        check("[64] (b2) the player calls the stack vendor",
            ns.Judge:SetOverride(16971, "vendor") == true)
        local rows = rowsFor(ns, { clam(200, 1) })
        check("[64] (b2) a floored stack the player called vendor mails 150, not 200",
            mailedTo(rows, "Amelia") == 150, snap(rows))
        check("[64] (b2) ...and the floor's own 50 stay in the bags",
            tonumber(rows[1] and rows[1].keepCount) == 50, snap(rows))
        ns.Judge:ClearOverride(16971)
    end

    -- (c) the mailbox's physical gates are untouched -- asked through HardGate,
    -- the same function QM-255's pass uses: a bound, a quest, an equipment-set
    -- and a conjured stack are never supply.
    world()
    do
        local w = mailPage()
        local ns = loadFresh(files)
        ns.db.roles = { bank = "Amelia" }
        me = "Brinwen"
        ns.Synd.Short = function() return {} end
        ns.Synd.Held = function() return 0 end
        ns.Equip.SetName = function(id) return id == 51004 and "PVP" or nil end
        local bound = clam(20, 1); bound.itemID, bound.bound = 51002, true
        local quest = clam(20, 2); quest.itemID, quest.quest = 51003, "item"
        local setItem = clam(20, 3); setItem.itemID, setItem.classID = 51004, 4
        local conjured = clam(20, 4); conjured.itemID, conjured.name = 51005, "Conjured Spring Water"
        ns.db.stock = { nocturne = {
            ["51002"] = { hold = 20, toon = "Nocturne" },
            ["51003"] = { hold = 20, toon = "Nocturne" },
            ["51004"] = { hold = 20, toon = "Nocturne" },
            ["51005"] = { hold = 20, toon = "Nocturne" },
        } }
        local rows = rowsFor(ns, { bound, quest, setItem, conjured })
        check("[64] (c) bound / quest / equipment-set / conjured are never supply",
            #mailRows(rows) == 0 and mailedTo(rows, "Amelia") == 0
            and holderRows(ns) == 0, snap(rows))
    end

    -- (d) a gap already met is no request: D.satisfied -- 20 wanted, 20 held.
    world()
    do
        local w = mailPage()
        local ns = loadFresh(files)
        ns.db.roles = { bank = "Amelia" }
        me = "Brinwen"
        ns.Synd.Short = function() return {} end
        ns.Synd.Held = heldFor({ nocturne = { ["16971"] = { held = 20 } } })
        ns.db.stock = nocturneClam(20)
        local rows = rowsFor(ns, { clam(200, 1) })
        check("[64] (d) a satisfied floor is no row at all",
            verdictsOnly(rows) == "vendor" and mailedTo(rows, "Amelia") == 0
            and holderRows(ns) == 0, snap(rows))
    end

    -- (e) Syndicator off is UNKNOWN, never a zero: no row, and the dump's own
    -- words say which read failed closed.
    world()
    do
        local w = mailPage()
        local ns = loadFresh(files)
        ns.db.roles = { bank = "Amelia" }
        me = "Brinwen"
        ns.Synd.Short = function() return {} end
        ns.Synd.Held = function() return nil end
        ns.db.stock = nocturneClam(20)
        local rows = rowsFor(ns, { clam(200, 1) })
        local pass = holderPassOf(ns)
        check("[64] (e) an unknown gap is never a zero: no row",
            verdictsOnly(rows) == "vendor" and mailedTo(rows, "Amelia") == 0
            and pass.rows == 0, snap(rows))
        check("[64] (e) ...and the pass names the read that failed closed",
            type(pass.why) == "string" and has(pass.why, "held unknown"),
            tostring(pass.why))
    end

    -- (f) the bank alt is never a sender here: its client runs QM-255's pass, and
    -- that is the one that answers a short toon there (no double direction).
    world()
    do
        local w = mailPage()
        local ns = loadFresh(files)
        ns.db.roles = { bank = "Amelia" }
        me = "Amelia"
        ns.Synd.Short = function() return {} end
        ns.Synd.Held = heldFor({ nocturne = { ["16971"] = { held = 0 } } })
        ns.db.stock = nocturneClam(20)
        local rows = rowsFor(ns, { clam(200, 1) })
        check("[64] (f) on the bank alt the holder pass makes no row",
            holderRows(ns) == 0, snap(rows))
        check("[64] (f) ...and QM-255's own pass is the one that answers",
            mailedTo(rows, "Nocturne") == 20, snap(rows))
    end

    -- (h) QM-100 keeps working: an item the bank alt SENT here is not bounced
    -- back just because somebody else is short of it.
    world()
    do
        local w = mailPage()
        local ns = loadFresh(files)
        ns.db.roles = { bank = "Amelia" }
        me = "Brinwen"
        ns.Synd.Short = function() return {} end
        ns.Synd.Held = heldFor({ nocturne = { ["16971"] = { held = 0 } } })
        ns.db.stock = nocturneClam(20)
        ns.db.sent = { [16971] = { to = "Brinwen", from = "Amelia", at = epoch, count = 20 } }
        local rows = rowsFor(ns, { clam(200, 1) })
        -- QM-100 answers at the VERDICT level too ("Sent here by Amelia"), so the
        -- row arrives here as `keep` -- and the demand pass must leave it there.
        check("[64] (h) a stack the bank alt sent here stays here (QM-100)",
            verdictsOnly(rows) == "keep"
            and rows[1] and rows[1].reason == "Sent here by Amelia"
            and mailedTo(rows, "Amelia") == 0
            and holderRows(ns) == 0, snap(rows))
    end

    _G.print = realPrint
    reset()
    out(("\n%d passed, %d failure(s)"):format(passes, failures))
    if failures > 0 then error("mailmoney harness failures: " .. failures) end
end

_G.RUN = run
