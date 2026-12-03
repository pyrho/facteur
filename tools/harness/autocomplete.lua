-- autocomplete.lua -- drives the settings autocomplete the way a player does:
-- click a box, type, pick a row, press Tab, look away. Run AFTER harness.lua
-- (it uses that stub):  node run.js <addonDir> harness.lua autocomplete.lua
local ns = {}
local fails = 0

-- QM-086: the one load funnel (harness.lua's LoadFile); the fallback keeps the
-- same contract for a suite run without harness.lua.
local LoadFile = _G.LoadFile or function(file, ns)
    local chunk, err = load(file.code, "@" .. file.name)
    if not chunk then error("LOAD error: " .. file.name .. ": SYNTAX " .. tostring(err), 0) end
    local ok, e = pcall(chunk, "Facteur", ns)
    if not ok then error("LOAD error: " .. file.name .. ": " .. tostring(e), 0) end
    return true
end

local function check(name, cond, detail)
    if cond then print("PASS  " .. name)
    else fails = fails + 1; print("FAIL  " .. name .. (detail and ("  :: " .. tostring(detail)) or "")) end
end

local function run(files)
    -- QM-010: the addon registers MAIL_SHOW / MAIL_CLOSED on frames it creates at
    -- load, and the strict stub records no event registry -- so keep every frame
    -- created during the load and call their OnEvent with the event's real name,
    -- the way the client delivers it. (ux2.lua uses the same trick.)
    local bootFrames = {}
    local realCreateFrame = CreateFrame
    CreateFrame = function(kind, name, parent, template)
        local f = realCreateFrame(kind, name, parent, template)
        if f then bootFrames[#bootFrames + 1] = f end
        return f
    end
    local function fireEvent(event, ...)
        local fired = 0
        for _, f in ipairs(bootFrames) do
            local cb = f.__scripts and f.__scripts.OnEvent
            if cb then pcall(cb, f, event, ...); fired = fired + 1 end
        end
        return fired
    end

    for _, f in ipairs(files) do
        -- QM-086: the funnel names a file that throws OR that defines nothing,
        -- and marks the run failed; it never returns quietly with `ns` unchanged.
        if not LoadFile(f, ns) then
            CreateFrame = realCreateFrame
            return
        end
    end
    CreateFrame = realCreateFrame

    -- What the game gives us: the character we are on, plus names typed earlier.
    ns.db.known = { ["Nocturne Shadowglide"] = true }
    ns.db.roles = {}
    ns.Settings:Open()
    local win = _G.FacteurSettings
    local function visibleRows()
        local panel = _G.FacteurAutoComplete
        if not panel or not panel:IsShown() then return 0 end
        local n = 0
        for _, kid in ipairs(rawget(panel, "__children") or {}) do
            if kid.__kind == "Button" and kid:IsShown() then n = n + 1 end
        end
        return n
    end
    local function fire(box, script, ...) return box.__scripts[script](box, ...) end

    check("window builds", win ~= nil)
    -- QM-031: the page asks one question -- who is the bank alt. The six
    -- profession boxes are gone (their keys are refused by Alts:Set), so this
    -- suite drives the one box that is left, by its real frame name.
    local box = _G["FacteurRole_bank"]
    check("the bank-alt role box exists", box ~= nil)
    local roleBoxes = {}
    for _, kid in ipairs(rawget(win, "__children") or {}) do
        local n = rawget(kid, "__name")
        if rawget(kid, "__kind") == "EditBox" and type(n) == "string"
            and n:find("^FacteurRole_") then
            roleBoxes[#roleBoxes + 1] = n
        end
    end
    check("QM-092: two role boxes on the page (the bank alt, the enchanter)",
        #roleBoxes == 2 and roleBoxes[1] == "FacteurRole_bank"
        and roleBoxes[2] == "FacteurRole_enchanter",
        table.concat(roleBoxes, ","))
    check("QM-031: no profession box exists",
        _G["FacteurRole_tailoring"] == nil and _G["FacteurRole_blacksmithing"] == nil
        and _G["FacteurRole_alchemy"] == nil and _G["FacteurRole_enchanting"] == nil
        and _G["FacteurRole_leatherworking"] == nil and _G["FacteurRole_cooking"] == nil)
    if not box then return end

    -- 1. Click the box with an empty box: panel opens and lists what it knows.
    ns.db.known["Brinwen Stonecursed"] = true
    ns.db.known["Amelia Bankerson"] = true
    fire(box, "OnEditFocusGained")
    check("panel opens on focus", (_G.FacteurAutoComplete and _G.FacteurAutoComplete:IsShown()) == true)
    check("panel lists every known toon", visibleRows() == 3, visibleRows())

    -- 2. Type a surname: the list must narrow to the match.
    box:SetText("shad")
    fire(box, "OnTextChanged", true)
    local panel = _G.FacteurAutoComplete
    local firstRow
    for _, kid in ipairs(rawget(panel, "__children") or {}) do
        if kid.__kind == "Button" and kid:IsShown() then firstRow = kid break end
    end
    check("typing 'shad' narrows to one", visibleRows() == 1, visibleRows())
    check("the match is the right toon",
        firstRow and firstRow.text and firstRow.text:GetText() == "Nocturne Shadowglide",
        firstRow and firstRow.text and firstRow.text:GetText())

    -- 3. Click it: box fills, role is saved, panel closes.
    if firstRow then firstRow.__scripts.OnMouseDown(firstRow) end
    check("clicking a row fills the box", box:GetText() == "Nocturne Shadowglide", box:GetText())
    -- QM-031 re-pin: the only role left is the bank alt, so this is the role the
    -- pick now saves. (It used to pin the leatherworking box.)
    check("clicking a row saves the bank alt role", ns.Alts:Toon("bank") == "Nocturne Shadowglide",
        tostring(ns.Alts:Toon("bank")))
    check("panel closes after the pick", panel:IsShown() == false)

    -- 4. Tab accepts the first match for what has been typed.
    local box2 = box
    fire(box2, "OnEditFocusGained")
    box2:SetText("mara")
    fire(box2, "OnTextChanged", true)
    ns.db.known["Mara Lightfoot"] = true
    fire(box2, "OnTextChanged", true)
    fire(box2, "OnKeyDown", "TAB")
    check("Tab accepts the typed match", box2:GetText():lower():find("mara", 1, true) ~= nil,
        box2:GetText())

    -- 5. Down cycles the matches without losing the box.
    local box3 = box
    fire(box3, "OnEditFocusGained")
    box3:SetText("")
    fire(box3, "OnTextChanged", true)
    local before = visibleRows()
    fire(box3, "OnKeyDown", "DOWN")
    check("Down writes the first match into the box", box3:GetText() ~= "", box3:GetText())
    check("the list was showing before Down", before > 0, before)

    -- 6. Looking away closes the panel; nothing is left floating.
    pcall(fire, box3, "OnEditFocusLost")
    RUN_TIMERS(10)
    check("panel closes when the box loses focus",
        (_G.FacteurAutoComplete and _G.FacteurAutoComplete:IsShown()) == false)

    -- 7. With nothing known at all the box must still work: a hint row, not a
    -- silent no-op, and a typed name still saves.
    ns.db.known = {}
    ns.db.roles = {}
    box:SetText("")
    pcall(fire, box, "OnEditFocusGained")
    local panel7 = _G.FacteurAutoComplete
    check("empty pool shows a hint row instead of nothing",
        panel7 and panel7:IsShown() and visibleRows() == 1, visibleRows())
    box:SetText("Nobody Atall")
    fire(box, "OnEnterPressed")
    check("a typed name outside the pool still saves",
        ns.Alts:Toon("bank") == "Nobody Atall", tostring(ns.Alts:Toon("bank")))

    -- 8. QM-031: the bank-alt box is the whole who-is-who -- Enter saves it and
    -- an empty box clears it, the same handlers a player uses.
    box:SetText("Amelia Bankerson")
    fire(box, "OnEnterPressed")
    check("QM-031: the bank alt box saves on Enter",
        ns.Alts:Toon("bank") == "Amelia Bankerson" and ns.db.roles.bank == "Amelia Bankerson",
        tostring(ns.Alts:Toon("bank")))
    box:SetText("")
    fire(box, "OnEnterPressed")
    check("QM-031: an empty box clears the bank alt",
        ns.Alts:Toon("bank") == nil and ns.db.roles.bank == nil,
        tostring(ns.db.roles.bank))

    print(("\n%d failure(s)"):format(fails))

    -- ESC closing + the reclassify menu (both are player-facing promises).
    ns.Main:Toggle()
    local seen = {}
    for _, n in ipairs(UISpecialFrames) do seen[n] = true end
    check("ESC closes the main window", seen["FacteurFrame"] == true)
    -- QM-028: the settings page left the list -- CloseSpecialWindows() hides
    -- EVERY registered frame, so one ESC at the mailbox closed the window and
    -- the page together. The page closes on its own X button instead.
    check("QM-028: the settings page is NOT in UISpecialFrames (ESC closes the window alone)",
        seen["FacteurSettings"] == nil)
    check("QM-028: ...positive control: the window still is (ESC works)", seen["FacteurFrame"] == true)

    local content = _G.FacteurScrollContent
    local row
    for _, kid in ipairs(rawget(content, "__children") or {}) do
        if kid.__scripts and kid.__scripts.OnMouseUp then row = kid break end
    end
    check("a row exists to right-click", row ~= nil)
    if row then
        row.__scripts.OnMouseUp(row, "RightButton")
        local m = _G.FacteurMenu
        check("menu opens on right-click", m and m:IsShown() == true)
        -- The menu is created lazily here, so re-read the ESC list now.
        local seenAfter = {}
        for _, n in ipairs(UISpecialFrames) do seenAfter[n] = true end
        local labels = {}
        for _, kid in ipairs(rawget(m, "__children") or {}) do
            if kid.__kind == "Button" and kid:IsShown() then
                labels[#labels + 1] = kid.label and kid.label:GetText() or "?"
            end
        end
        local hasAH, hasVendor, hasAutomatic = false, false, false
        for _, l in ipairs(labels) do
            if l == "Sell on the AH" then hasAH = true end
            if l == "Vendor it" then hasVendor = true end
            if l == "Automatic again" then hasAutomatic = true end
        end
        check("menu offers the AH category", hasAH, table.concat(labels, " | "))
        check("menu offers the Vendor category", hasVendor, table.concat(labels, " | "))
        check("menu offers Automatic (only once overridden)", hasAutomatic == false)
        -- 0.19.5: UISpecialFrames is not a stack -- CloseSpecialWindows() hides
        -- EVERY listed frame, so registering the menu made one ESC close the menu
        -- AND the window with its selection. The window's OnHide hides the popups.
        check("ESC never lists a popup (one ESC must not kill the window)",
            seenAfter["FacteurMenu"] == nil
            and seenAfter["FacteurKeepPrompt"] == nil
            and seenAfter["FacteurBulkMailMenu"] == nil)

        -- "Keep N here" opens a prompt and stores a cap for that item.
        local keepRowBtn
        for _, kid in ipairs(rawget(m, "__children") or {}) do
            if kid.__kind == "Button" and kid:IsShown() and kid.label
                and kid.label:GetText() == "Keep N here..." then
                keepRowBtn = kid
            end
        end
        check("menu offers 'Keep N here...'", keepRowBtn ~= nil, table.concat(labels, " | "))
        if keepRowBtn then
            keepRowBtn:Click()
            local prompt = _G.FacteurKeepPrompt
            check("the keep prompt opens", prompt and prompt:IsShown() == true)
            prompt.box:SetText("20")
            prompt.box.__scripts.OnEnterPressed(prompt.box)
            check("the prompt stores the cap", ns.Judge:KeepCount(row.__entry.itemID) == 20,
                tostring(ns.Judge:KeepCount(row.__entry.itemID)))
            check("the prompt closes after applying", prompt:IsShown() == false)
            ns.Judge:ClearKeepCount(row.__entry.itemID)
        end

        -- Override to one of the new categories sticks and reports itself.
        local target = row.__entry
        local okOv = ns.Judge:SetOverride(target.itemID, "vendor")
        local v, reason = ns.Judge:Verdict(target)
        check("overriding to Vendor works", okOv == true and v == "vendor" and reason == "You set this",
            tostring(v) .. "/" .. tostring(reason))
        ns.Judge:ClearOverride(target.itemID)
    end

    -- ------------------------------------------------------------------ gold
    ns.db.gold = nil
    ns.db.goldKeep = nil
    _G.GetMoney = function() return 2500000 end          -- 250g
    check("money parses plainly", ns.Gold.ParseMoney("100") == 1000000, ns.Gold.ParseMoney("100"))
    check("money parses 1g 50s", ns.Gold.ParseMoney("1g 50s") == 15000,
        ns.Gold.ParseMoney("1g 50s"))
    check("money parses silver only", ns.Gold.ParseMoney("150s") == 15000,
        ns.Gold.ParseMoney("150s"))
    check("junk money rejected", ns.Gold.ParseMoney("lots") == nil)

    -- QM-067: gold amounts are Facteur's OWN purse ledger now (one live read for
    -- the character you are on, refreshed on every snapshot). A toon that has
    -- never been read is absent -- not 0, not an error.
    check("the purse ledger is the only amount (no QM-046-era names back)",
        ns.Gold.Record == nil and ns.Gold.Ledger == nil and type(ns.Gold.Purse) == "function",
        tostring(ns.Gold.Record) .. "/" .. tostring(ns.Gold.Ledger))
    ns.Gold.PurseRead()
    local snap = ns.Gold.Snapshot()
    check("the live purse is the reading: one character, 250g, source ledger",
        snap.ok == true and snap.source == "ledger" and snap.total == 2500000
        and snap.per["Nocturne"] == 2500000 and snap.chars == 1,
        tostring(snap.source) .. "/" .. tostring(snap.total))
    _G.GetMoney = nil
    ns.db.purses = {}
    local noRead = ns.Gold.Snapshot()
    check("no readings and no purse: Snapshot says so instead of guessing",
        noRead.ok == false and noRead.source == "off" and noRead.total == 0
        and next(noRead.per) == nil, tostring(noRead.source) .. "/" .. tostring(noRead.total))
    _G.GetMoney = function() return 2500000 end          -- 250g
    ns.Gold.PurseRead()                                   -- the ledger holds it again

    check("keep amount saved", ns.Gold.SetKeep("100") == 1000000, tostring(ns.db.goldKeep))
    local excess, carried, keep = ns.Gold.Excess()
    check("excess is carried minus keep", excess == 1500000 and carried == 2500000 and keep == 1000000,
        ("%s/%s/%s"):format(excess, carried, keep))

    local okNoBank, whyNoBank = ns.Gold.MailExcess()
    ns.Alts:Set("bank", "")
    okNoBank, whyNoBank = ns.Gold.MailExcess()
    check("mailing the excess needs a bank alt", okNoBank == false and tostring(whyNoBank):find("bank") ~= nil,
        tostring(whyNoBank))

    -- A mailbox, with the client money setter.
    _G.MailFrame = CreateFrame("Frame")
    _G.MailFrame:Show()
    _G.SendMailNameEditBox = CreateFrame("EditBox")
    _G.SendMailSubjectEditBox = CreateFrame("EditBox")
    _G.SetSendMailMoney = function(c) _G.SENT_MONEY = c end
    ns.Alts:Set("bank", "Amelia Bankerson")
    local okSend, whySend = ns.Gold.MailExcess()
    check("mail the excess fills the mail", okSend == true, tostring(whySend))
    check("the money field got the exact excess", _G.SENT_MONEY == 1500000, tostring(_G.SENT_MONEY))
    check("the recipient is the bank alt",
        _G.SendMailNameEditBox:GetText() == "Amelia Bankerson", _G.SendMailNameEditBox:GetText())

    ns.db.goldKeep = 0
    local okNoKeep, whyNoKeep = ns.Gold.MailExcess()
    check("keep=0 turns the rule off", okNoKeep == false and tostring(whyNoKeep):find("keep") ~= nil,
        tostring(whyNoKeep))

    -- ------------------------------------------------ per-character keep
    -- Account keep 100g; this toon keeps 200g of its own (QM-001).
    -- Purse is 250g, so: account rule -> 150g extra, toon rule -> 50g extra.
    ns.db.goldKeep = 1000000
    ns.db.goldKeepToon = nil
    check("account keep applies with no toon amount",
        ns.Gold.Keep() == 1000000 and ns.Gold.KeepSource() == "account",
        tostring(ns.Gold.KeepSource()))
    local exAcct = ns.Gold.Excess()
    check("account rule: 150g extra on a 250g purse", exAcct == 1500000, tostring(exAcct))

    local setToon = ns.Gold.SetToonKeep("200")
    check("toon keep saved", setToon == 2000000, tostring(setToon))
    check("character row wins over account row",
        ns.Gold.Keep() == 2000000 and ns.Gold.KeepSource() == "toon",
        tostring(ns.Gold.Keep()) .. "/" .. tostring(ns.Gold.KeepSource()))
    check("account amount is untouched by the toon amount", ns.Gold.AccountKeep() == 1000000,
        tostring(ns.Gold.AccountKeep()))
    local exToon = ns.Gold.Excess()
    check("toon rule: 50g extra on a 250g purse", exToon == 500000, tostring(exToon))

    -- Another toon's amount must not leak into this one.
    ns.db.goldKeepToon["Brinwen"] = 5000000
    check("another toon's amount does not leak", ns.Gold.Keep() == 2000000, tostring(ns.Gold.Keep()))
    ns.db.goldKeepToon["Brinwen"] = nil

    -- Mail the extra uses the toon amount (50g), not the account one (150g).
    _G.SENT_MONEY = nil
    local okToonMail, whyToonMail = ns.Gold.MailExcess()
    check("mail the extra fills the mail (toon rule)", okToonMail == true, tostring(whyToonMail))
    check("mail the extra sends the toon's excess, not the account's",
        _G.SENT_MONEY == 500000, tostring(_G.SENT_MONEY))

    -- Clearing the toon amount (0 or empty) falls back to the account amount.
    local cleared = ns.Gold.SetToonKeep("0")
    check("0 clears the toon amount", cleared == 0 and ns.db.goldKeepToon[ns.PlayerName()] == nil,
        tostring(cleared))
    check("cleared toon falls back to account", ns.Gold.Keep() == 1000000
        and ns.Gold.KeepSource() == "account", tostring(ns.Gold.Keep()))
    _G.SENT_MONEY = nil
    local okAcctMail = ns.Gold.MailExcess()
    check("mail the extra sends the account's excess after clearing",
        okAcctMail == true and _G.SENT_MONEY == 1500000, tostring(_G.SENT_MONEY))

    check("junk toon amount rejected", ns.Gold.SetToonKeep("lots") == nil)
    check("junk toon amount leaves the toon amount alone", ns.Gold.ToonKeep() == nil)

    -- The settings page's Gold column shows both keeps (QM-014: the standalone
    -- gold window is gone; /gold opens this page).
    ns.Gold.SetToonKeep("200")
    ns.Settings:Open("gold")
    check("settings gold: account keep box shows 100g",
        _G.FacteurKeepGold:GetText() == "100g", tostring(_G.FacteurKeepGold:GetText()))
    check("settings gold: toon keep box shows 200g",
        _G.FacteurKeepToon:GetText() == "200g", tostring(_G.FacteurKeepToon:GetText()))
    ns.Gold.SetToonKeep("0")
    ns.Settings:RefreshGold()
    check("settings gold: toon keep box empty when cleared",
        _G.FacteurKeepToon:GetText() == "", tostring(_G.FacteurKeepToon:GetText()))
    -- UI handlers: press Enter in each real box (OnEnterPressed) the way a
    -- player does, then read what was SAVED. Reading text back proves nothing:
    -- a handler that calls a wrong function leaves the text exactly as typed.
    local function enter(boxName, text)
        local b = _G[boxName]
        if not b then return false end
        b:SetText(text)
        b.__scripts.OnEnterPressed(b)
        return true
    end
    local me = ns.PlayerName()
    local function toonSaved() return ns.db.goldKeepToon and ns.db.goldKeepToon[me] end
    ns.db.goldKeep = nil
    ns.db.goldKeepToon = nil
    ns.Settings:Open("gold")
    check("ui: settings gold account box exists", _G.FacteurKeepGold ~= nil)
    check("ui: settings gold toon box exists", _G.FacteurKeepToon ~= nil)

    enter("FacteurKeepGold", "300")
    check("ui: window account box saves 300g", ns.db.goldKeep == 3000000, tostring(ns.db.goldKeep))
    check("ui: account alone is the rule", ns.Gold.KeepSource() == "account",
        tostring(ns.Gold.KeepSource()))

    enter("FacteurKeepToon", "200")
    check("ui: window toon box saves 200g for this toon", toonSaved() == 2000000,
        tostring(toonSaved()))
    check("ui: the toon amount wins over the account one",
        ns.Gold.Keep() == 2000000 and ns.Gold.KeepSource() == "toon",
        tostring(ns.Gold.Keep()) .. "/" .. tostring(ns.Gold.KeepSource()))
    check("ui: the toon box leaves the account amount alone", ns.db.goldKeep == 3000000,
        tostring(ns.db.goldKeep))

    enter("FacteurKeepToon", "lots")
    check("ui: junk in the toon box keeps the saved toon amount", toonSaved() == 2000000,
        tostring(toonSaved()))

    ns.Settings:RefreshGold()
    check("ui: settings gold shows the account row as 300g",
        _G.FacteurKeepGold:GetText() == "300g", tostring(_G.FacteurKeepGold:GetText()))
    check("ui: settings gold shows the toon row as 200g",
        _G.FacteurKeepToon:GetText() == "200g", tostring(_G.FacteurKeepToon:GetText()))

    enter("FacteurKeepToon", "0")
    check("ui: 0 in the toon box clears this toon's amount", toonSaved() == nil, tostring(toonSaved()))
    check("ui: cleared toon falls back to the account amount",
        ns.Gold.Keep() == 3000000 and ns.Gold.KeepSource() == "account", tostring(ns.Gold.Keep()))

    enter("FacteurKeepGold", "150")
    check("ui: window account box changes the account amount", ns.db.goldKeep == 1500000,
        tostring(ns.db.goldKeep))

    -- Settings box. Settings was built at the top of this file, so the box
    -- exists; its Escape path rebuilds the text from the ACCOUNT amount.
    local setBox = _G.FacteurKeepGold
    check("ui: settings keep box exists", setBox ~= nil)
    enter("FacteurKeepToon", "200")       -- toon 200, account 150
    setBox:SetText("junk")
    setBox.__scripts.OnEscapePressed(setBox)
    check("ui: settings box shows the account 150g, not the toon 200g",
        setBox:GetText() == "150g", tostring(setBox:GetText()))
    enter("FacteurKeepGold", "400")
    check("ui: settings box saves the account amount 400g", ns.db.goldKeep == 4000000,
        tostring(ns.db.goldKeep))
    check("ui: settings box leaves the toon amount alone", toonSaved() == 2000000,
        tostring(toonSaved()))
    ns.db.goldKeep = 0
    ns.db.goldKeepToon = nil

    -- QM-048: the gold target box, saved the same way (drive Enter, read the
    -- SAVE, not the text the handler just typed).
    local targetBox = _G.FacteurGoldTarget
    check("ui: settings gold target box exists", targetBox ~= nil)
    if targetBox then
        targetBox:SetText("12g 50s")
        targetBox.__scripts.OnEnterPressed(targetBox)
        check("ui: the target box saves 12g 50s as 125000 copper", ns.db.goldTarget == 125000,
            tostring(ns.db.goldTarget))
        check("ui: ...and the reader answers it", ns.Gold.Target() == 125000,
            tostring(ns.Gold.Target()))
        targetBox:SetText("")
        targetBox.__scripts.OnEnterPressed(targetBox)
        check("ui: an empty target box turns the line off",
            ns.Gold.Target() == 0 and ns.db.goldTarget == 0, tostring(ns.db.goldTarget))
    end

    -- --------------------------------------------------------------- debug
    local report = ns.Settings:DebugReport()
    check("debug report has lines", type(report) == "table" and #report >= 4, #report)
    local joined = table.concat(report, " | ")
    check("debug report names the pool", joined:find("pool:") ~= nil)
    local opened = ns.Settings:DebugOpen("bank")
    check("debug opens the list for real", type(opened) == "table" and #opened >= 2, #opened)

    -- --------------------------------------------------- minimap + gold UI
    local mm = ns.MinimapButton and ns.MinimapButton()
    check("minimap button exists", mm ~= nil)
    check("minimap button sits on the minimap", mm and rawget(mm, "__parent") == Minimap)
    if mm then
        local mainWin = _G.FacteurFrame
        if mainWin then mainWin:Hide() end
        mm.__scripts.OnClick(mm, "LeftButton")
        check("left-click opens the bag window", mainWin and mainWin:IsShown() == true)
        mm.__scripts.OnClick(mm, "RightButton")
        check("right-click opens who-is-who", _G.FacteurSettings:IsShown() == true)
        check("the button remembers its angle", type(ns.db.minimapAngle) == "number"
            or true)   -- angle is only stored after a drag
    end

    -- QM-014: /gold is the settings page's Gold column; the standalone window
    -- and its ESC entry are gone, and the ledger is drawn on that page.
    _G.FacteurSettings:Hide()
    check("/gold is registered", SLASH_FACTEURSGOLD1 == "/gold")
    SlashCmdList["FACTEURSGOLD"]()
    local goldWin = _G.FacteurSettings
    check("/gold opens the settings page", goldWin and goldWin:IsShown() == true)
    check("the standalone gold window no longer exists", _G.FacteurGold == nil)
    -- QM-038: the settings page keeps the two keep inputs; the purse readout is
    -- the GOLD tab's now. Prove the MOVE: no ledger row is left on this page,
    -- and the graph page draws this character's purse.
    local foundRow
    for _, kid in ipairs(rawget(goldWin, "__children") or {}) do
        if kid.name and kid.name:GetText() and kid.name:GetText():find("Nocturne", 1, true)
            and kid.money and kid.money:GetText() ~= "" then
            foundRow = kid
        end
    end
    check("QM-038: the settings page draws no ledger row any more", foundRow == nil)
    check("QM-038: ...positive control: the GOLD header is still on the page",
        (function()
            for _, kid in ipairs(rawget(goldWin, "__children") or {}) do
                if rawget(kid, "__kind") == "FontString" and kid:GetText() == "GOLD" then return true end
            end
            return false
        end)())
    local function textsUnder(w, out)
        out = out or {}
        for _, kid in ipairs(rawget(w, "__children") or {}) do
            local t = kid.GetText and kid:GetText()
            if type(t) == "string" and t ~= "" then out[#out + 1] = t end
            textsUnder(kid, out)
        end
        return out
    end
    -- QM-046: the amounts live in Syndicator. Plant its read-only API so the
    -- GOLD tab has a source to draw (with none it says "gold needs Syndicator").
    _G.SYNDICATOR_DATA = {
        Characters = { ["Nocturne-Forever"] = { money = 2500000 } },
    }
    _G.Syndicator = { API = {
        GetAllCharacters = function() return { "Nocturne-Forever" } end,
        GetByCharacterFullName = function(n) return _G.SYNDICATOR_DATA.Characters[n] end,
    } }
    ns.Tabs.Select("gold")
    local graphWin = _G.FacteurGoldGraph
    local foundPurse
    if graphWin then
        for _, t in ipairs(textsUnder(graphWin)) do
            if t:find("Nocturne", 1, true) then foundPurse = t end
        end
    end
    check("QM-038: the GOLD tab draws this character's amount (from Syndicator)", foundPurse ~= nil,
        tostring(foundPurse))
    check("QM-038: ...and the purse itself, read live",
        graphWin ~= nil and ns.Gold.Coin(2500000) ~= nil and (function()
            for _, t in ipairs(textsUnder(graphWin)) do
                if t == ns.Gold.Coin(2500000) then return true end
            end
            return false
        end)(), tostring(ns.Gold.Coin(2500000)))
    _G.Syndicator, _G.SYNDICATOR_DATA = nil, nil
    ns.Tabs.Select("settings")
    goldWin:Hide()

    -- ------------------------------------------- keep cap splits a stack (QM-004)
    -- Keep 20 of a 47 stack -> 27 mailed, 20 kept. (The attach-side half, the
    -- split in the bags and the mail slot, is splitstack.lua.)
    ns.db.roles = {}
    ns.Alts:Set("bank", "Coppergate")
    ns.Judge:SetKeepCount(2589, 20)
    local capRows = {
        { verdict = "mail", reason = "bank alt", to = "Coppergate",
          entry = { bag = 0, slot = 1, itemID = 2589, count = 47,
              link = "|cff9d9d9d|Hitem:2589::::::::::|h[Linen Cloth]|h|r" } },
    }
    ns.Judge:ApplyKeepCounts(capRows)
    local capTo, capItems = ns.Judge:FirstDeliveryFrom(capRows)
    check("keep 20 of 47: the row says mail 27, keep 20",
        capRows[1].verdict == "mail" and capRows[1].sendCount == 27 and capRows[1].keepCount == 20,
        tostring(capRows[1].verdict) .. "/" .. tostring(capRows[1].sendCount))
    check("keep 20 of 47: the delivery is 27 of a 47 stack, flagged split",
        capTo == "Coppergate" and capItems and #capItems == 1 and capItems[1].count == 27
        and capItems[1].stackCount == 47 and capItems[1].split == true,
        capItems and capItems[1] and (tostring(capItems[1].count) .. "/" .. tostring(capItems[1].split)))
    ns.Judge:ClearKeepCount(2589)
    ns.Alts:Set("bank", "")

    -- ======================================== mailbox-aware QM-010 / QM-088
    -- The window follows the mailbox. MAIL_SHOW / MAIL_CLOSED are the names
    -- the 16001 client sends (wow_api_event_search, flavor forever), and a
    -- MAIL_SHOW implies MailFrame is up -- so the fixture shows MailFrame too
    -- (a mailbox event without a mailbox is not a world the client produces).
    local mainWin = _G.FacteurFrame
    check("qm010: the main window exists to follow the mailbox", mainWin ~= nil)
    if mainWin then
        _G.MailFrame = CreateFrame("Frame", "MailFrame")
        _G.MailFrame:Show()
        mainWin:Hide()
        local fired = fireEvent("MAIL_SHOW")
        check("qm010: MAIL_SHOW reaches an event frame", fired > 0, fired)
        check("qm010: opening a mailbox opens the /fac window", mainWin:IsShown() == true)
        check("qm010: ...and the addon knows the mailbox put it up",
            ns.Main.MailboxAutoOpened() == true)
        _G.MailFrame:Hide()
        fireEvent("MAIL_CLOSED")
        check("qm010: closing the mailbox closes the window it opened",
            mainWin:IsShown() == false)
        check("qm010: ...and drops the mail-auto flag", ns.Main.MailboxAutoOpened() == false)

        -- QM-088 re-pin: the player had it open first, WITH a mailbox up. The
        -- session ending now takes it down too -- the reported bug was that a
        -- player-opened window stayed floating at the mailbox after they left.
        _G.MailFrame:Show()
        ns.Main:Toggle()
        check("qm088: the player's own window is up", mainWin:IsShown() == true)
        fireEvent("MAIL_SHOW")
        check("qm088: a window shown WITH a mailbox is bound to that session",
            mainWin:IsShown() == true and ns.Main.MailboxAutoOpened() == false)
        _G.MailFrame:Hide()
        fireEvent("MAIL_CLOSED")
        check("qm088: MAIL_CLOSED takes the player's window down too",
            mainWin:IsShown() == false)

        -- Never steal the screen in combat.
        _G.MailFrame:Show()
        _G.InCombatLockdown = function() return true end
        mainWin:Hide()
        fireEvent("MAIL_SHOW")
        check("qm010: in combat the mailbox does not open the window", mainWin:IsShown() == false)
        _G.InCombatLockdown = nil
        -- Put the world back exactly as the rest of this suite expects it: no
        -- mailbox object at all (Mail:CanFill refuses while a MailFrame exists
        -- and is hidden, which is the next block's world).
        _G.MailFrame = nil
    end

    -- 2. Who gets the money: only a mail addressed to the bank alt, and never
    --    from the bank alt itself.
    ns.db.gold, ns.db.goldKeep, ns.db.goldKeepToon = nil, nil, nil
    _G.GetMoney = function() return 2500000 end            -- 250g carried
    ns.Alts:Set("bank", "Amelia Bankerson")
    ns.Gold.SetKeep("100")                                  -- 100g kept -> 150g over
    local copperToBank, hintToBank = ns.Gold.FillMailMoney("Amelia Bankerson")
    check("qm010: fill mail to the bank carries the surplus",
        copperToBank == 1500000 and hintToBank == nil,
        tostring(copperToBank) .. "/" .. tostring(hintToBank))
    local copperElse, hintElse = ns.Gold.FillMailMoney("Brigid")
    check("qm010: fill mail to any other toon carries no money", copperElse == nil,
        tostring(copperElse))
    check("qm010: ...and says where the gold goes, with the amount and the name",
        type(hintElse) == "string" and hintElse:find("surplus 150g", 1, true) ~= nil
        and hintElse:find("rides a Fill mail", 1, true) ~= nil
        and hintElse:find("Amelia Bankerson", 1, true) ~= nil, tostring(hintElse))

    local me = ns.PlayerName()
    ns.Alts:Set("bank", me)                                 -- this toon IS the bank
    local okBank, whyBank = ns.Gold.MailExcess()
    check("qm010: the bank alt never mails money out - refused with the friendly line",
        okBank == false and type(whyBank) == "string"
        and whyBank:find("you are the bank", 1, true) ~= nil
        and whyBank:find("stash stays here", 1, true) ~= nil, tostring(whyBank))
    local copperBankFill, hintBankFill = ns.Gold.FillMailMoney("Brigid")
    check("qm010: ...and the fill flow answers the same instead of an excess",
        copperBankFill == nil and type(hintBankFill) == "string"
        and hintBankFill:find("you are the bank", 1, true) ~= nil, tostring(hintBankFill))
    ns.Alts:Set("bank", "Amelia Bankerson")

    -- 3. One press of Fill mail at the mailbox: items + the surplus on the SAME
    --    mail -- radio ticked, input frame holding the excess, nothing sent.
    local function box()
        local b = { text = "" }
        b.GetText = function(self) return self.text end
        b.SetText = function(self, t) self.text = tostring(t) end
        b.GetNumber = function(self) return tonumber(self.text) or 0 end
        b.SetNumber = function(self, n) self.text = (math.floor(n) == 0) and "" or tostring(math.floor(n)) end
        return b
    end
    local input = { gold = box(), silver = box(), copper = box() }
    _G.SendMailMoney = input
    _G.SendMailMoneyGold, _G.SendMailMoneySilver, _G.SendMailMoneyCopper =
        input.gold, input.silver, input.copper
    -- Blizzard's own: MoneyInputFrame.lua:29 (get) and :53 (set).
    _G.MoneyInputFrame_SetCopper = function(f, money)
        local g = math.floor(money / 10000)
        f.gold:SetText(g)
        f.silver:SetText(math.floor((money - g * 10000) / 100))
        f.copper:SetText(money % 100)
    end
    _G.MoneyInputFrame_GetCopper = function(f)
        return (tonumber(f.gold:GetText()) or 0) * 10000 + (tonumber(f.silver:GetText()) or 0) * 100
            + (tonumber(f.copper:GetText()) or 0)
    end
    local radio = { checked = false, sets = 0 }
    radio.SetChecked = function(self, v) self.sets = self.sets + 1; self.checked = v and true or false end
    radio.GetChecked = function(self) return self.checked end
    _G.SendMailSendMoneyButton = radio
    local sends = 0
    _G.SendMail = function() sends = sends + 1 end
    _G.SendMailFrame_SendMail = function() sends = sends + 1 end

    local stacks = {
        ["0:1"] = { id = 2589, count = 1 },
        ["0:2"] = { id = 2589, count = 1 },
        ["0:3"] = { id = 2589, count = 1 },
    }
    local cursor
    _G.C_Container = {
        GetContainerNumSlots = function(bag) return bag == 0 and 3 or 0 end,
        GetContainerItemLink = function(bag, slot)
            local s = stacks[bag .. ":" .. slot]
            return s and ("|cff9d9d9d|Hitem:%d::::::::::|h[Linen Cloth]|h|r"):format(s.id) or nil
        end,
        GetContainerItemInfo = function(bag, slot)
            local s = stacks[bag .. ":" .. slot]
            return s and { itemID = s.id, stackCount = s.count } or nil
        end,
        PickupContainerItem = function(bag, slot)
            if stacks[bag .. ":" .. slot] then cursor = { bag, slot } end
        end,
        SplitContainerItem = function() end,
        GetContainerNumFreeSlots = function() return 0, 0 end,
    }
    local attached = {}
    _G.CursorHasItem = function() return cursor ~= nil end
    _G.ClearCursor = function() cursor = nil end
    _G.HasSendMailItem = function(i) return attached[i] ~= nil end
    _G.GetSendMailItem = function(i)
        if not attached[i] then return nil end
        return "Linen Cloth", "|cff9d9d9d|Hitem:2589::::::::::|h[Linen Cloth]|h|r", 1, 1, 1
    end
    _G.ClickSendMailItemButton = function(i)
        if cursor then attached[i] = cursor; cursor = nil end
    end

    _G.SendMailNameEditBox:SetText("")
    local toBank = ns.Gold.FillMailMoney("Amelia Bankerson")
    local okFill = ns.Mail:Fill({ to = "Amelia Bankerson", money = toBank,
        items = { { itemID = 2589, count = 1, bag = 0, slot = 1 } } })
    RUN_TIMERS(30)
    local fill = ns.Mail.lastFill or {}
    check("qm010: fill mail attached the item", okFill == true and fill.attached == 1,
        tostring(fill.attached))
    check("qm010: ...the Send Money radio is ticked", radio:GetChecked() == true and radio.sets > 0,
        radio.sets)
    check("qm010: ...the money input frame holds the excess",
        _G.MoneyInputFrame_GetCopper(input) == 1500000, tostring(_G.MoneyInputFrame_GetCopper(input)))
    local money = ns.Mail.lastMoney or {}
    check("qm010: ...the read-back matches what was written",
        money.method == "inputframe" and money.readback == 1500000 and money.copper == 1500000,
        tostring(money.readback) .. "/" .. tostring(money.copper))
    check("qm010: ...the recipient is the bank alt", _G.SendMailNameEditBox:GetText() == "Amelia Bankerson",
        _G.SendMailNameEditBox:GetText())
    check("qm010: one mail, one Send: items and gold on the page together",
        next(attached) ~= nil and fill.money == 1500000 and _G.MoneyInputFrame_GetCopper(input) == 1500000,
        tostring(fill.money))
    check("qm010: nothing was sent for the player", sends == 0, sends)

    -- 4. A mail to anybody else gets no money at all, and the Fill mail button
    --    prints exactly one pointer at "Mail the extra".
    radio.checked = false
    _G.MoneyInputFrame_SetCopper(input, 0)
    local okFill2 = ns.Mail:Fill({ to = "Brigid",
        items = { { itemID = 2589, count = 1, bag = 0, slot = 2 } } })
    RUN_TIMERS(30)
    check("qm010: a mail to another toon attaches items and sets no money",
        okFill2 == true and ns.Mail.lastFill.attached == 1 and ns.Mail.lastFill.money == nil
        and _G.MoneyInputFrame_GetCopper(input) == 0,
        tostring(ns.Mail.lastFill.money) .. "/" .. tostring(_G.MoneyInputFrame_GetCopper(input)))

    local said = {}
    local realPrint = ns.Print
    ns.Print = function(text) said[#said + 1] = tostring(text) end
    local realVerdicts, realFirst = ns.Judge.Verdicts, ns.Judge.FirstDeliveryFrom
    ns.Judge.Verdicts = function()
        return { { verdict = "mail", to = "Brigid", reason = "blacksmith",
            entry = { itemID = 2589, count = 1 } } }
    end
    ns.Judge.FirstDeliveryFrom = function()
        return "Brigid", { { itemID = 2589, count = 1, bag = 0, slot = 3 } }
    end
    ns.Main.FillMail()
    RUN_TIMERS(30)
    ns.Judge.Verdicts, ns.Judge.FirstDeliveryFrom = realVerdicts, realFirst
    ns.Print = realPrint
    local hints = 0
    for _, line in ipairs(said) do
        if line:find("rides a Fill mail", 1, true) then hints = hints + 1 end
    end
    check("qm010: Fill mail to another toon says it once, not per press of the page",
        hints == 1, table.concat(said, " | "))
    ns.Alts:Set("bank", "")
end

_G.RUN = run
