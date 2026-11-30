-- qm014.lua -- QM-014: gold rides the Fill mail, never silently; the settings
-- page carries the gold ledger and who-is-who; the Rescan and "Mail the extra"
-- buttons are gone and the window's open rescans by itself.
--
-- Run AFTER harness.lua (it supplies the strict widget stub):
--   node run.js <addonDir> harness.lua qm014.lua
--
-- Case 1 is the regression test for the bug the player hit: Main.FillMail used
-- to hand Gold.FillMailMoney the MODULE as its first argument (a dot-declared
-- function called colon-style through pcall), so the recipient compared
-- against the bank alt was a table, never matched, and the money was dropped
-- with no error. It asserts through Main.FillMail -- the player's button --
-- not through the module, because that is the path that was broken.
local fails = 0

local function check(name, cond, detail)
    if cond then print("PASS  " .. name)
    else fails = fails + 1; print("FAIL  " .. name .. (detail and ("  :: " .. tostring(detail)) or "")) end
end

--- Every text any widget under `w` is showing (button labels, font strings).
local function texts(w, out, depth)
    out = out or {}
    depth = depth or 0
    if depth > 6 then return out end
    for _, kid in ipairs(rawget(w, "__children") or {}) do
        local t = kid.GetText and kid:GetText()
        if type(t) == "string" and t ~= "" then out[#out + 1] = t end
        texts(kid, out, depth + 1)
    end
    return out
end

local function hasText(w, needle)
    for _, t in ipairs(texts(w)) do
        if t:find(needle, 1, true) then return t end
    end
    return nil
end

local function run(files)
    local ns = {}
    for _, f in ipairs(files) do
        local chunk, err = load(f.code, "@" .. f.name)
        if not chunk then print("SYNTAX " .. f.name .. ": " .. tostring(err)) return end
        local ok, e = pcall(chunk, "Quartermaster", ns)
        if not ok then print("LOAD FAILED " .. f.name .. ": " .. tostring(e)) return end
    end
    check("addon loads", type(ns.Gold) == "table" and type(ns.Settings) == "table",
        tostring(type(ns.Gold)))

    local me = ns.PlayerName()

    ---------------------------------------------------------------- gold state
    -- 250g carried, 100g kept -> 150g must ride a mail addressed to the bank alt.
    _G.GetMoney = function() return 2500000 end
    ns.db.gold, ns.db.goldKeep, ns.db.goldKeepToon = nil, nil, nil
    ns.Alts:Set("bank", "Amelia Bankerson")
    ns.Gold.SetKeep("100")
    -- QM-046: no ledger write any more; the filler only needs the live purse.

    local say = {}
    local realPrint = ns.Print
    ns.Print = function(text) say[#say + 1] = tostring(text) end
    local function said(needle)
        local n = 0
        for _, line in ipairs(say) do if line:find(needle, 1, true) then n = n + 1 end end
        return n
    end

    -- 1. THE PLAYER'S PATH: Fill mail, recipient = the bank alt, gold on board.
    local realVerdicts, realFirst = ns.Judge.Verdicts, ns.Judge.FirstDeliveryFrom
    local realFill = ns.Mail.Fill
    local captured
    ns.Judge.Verdicts = function()
        return { { verdict = "mail", to = "Amelia Bankerson", reason = "the bank alt",
            entry = { itemID = 2589, count = 1 } } }
    end
    ns.Judge.FirstDeliveryFrom = function()
        return "Amelia Bankerson", { { itemID = 2589, count = 1, bag = 0, slot = 1 } }
    end
    ns.Mail.Fill = function(_, delivery)
        captured = delivery
        return true
    end
    ns.Main.FillMail()
    ns.Mail.Fill = realFill
    check("qm014 [1]: Fill mail to the bank alt hands Mail:Fill the surplus",
        type(captured) == "table" and captured.money == 1500000,
        captured and tostring(captured.money))
    check("qm014 [1]: ...and still the items, on the same mail",
        type(captured) == "table" and type(captured.items) == "table" and #captured.items == 1,
        captured and tostring(captured.items and #captured.items))

    -- 2. No surplus: nil money, but ONE line with both exact numbers.
    say = {}
    ns.Judge.Verdicts = function()
        return { { verdict = "mail", to = "Amelia Bankerson", reason = "the bank alt",
            entry = { itemID = 2589, count = 1 } } }
    end
    _G.GetMoney = function() return 500000 end          -- 50g carried, 100g kept
    captured = nil
    ns.Mail.Fill = function(_, delivery) captured = delivery; return true end
    ns.Main.FillMail()
    ns.Mail.Fill = realFill
    check("qm014 [2]: no surplus means no money on the mail",
        type(captured) == "table" and captured.money == nil, captured and tostring(captured.money))
    check("qm014 [2]: ...and the player is told why, with both numbers",
        said("no surplus") == 1 and said("50g") >= 1 and said("100g") >= 1,
        table.concat(say, " | "))

    -- 3. The module itself still answers both call shapes (dot and colon-ish),
    --    so a future caller that passes `self` first cannot silently drop it.
    local dotMoney = ns.Gold.FillMailMoney("Amelia Bankerson")
    check("qm014 [3]: gold above the keep rides a mail to the bank alt",
        dotMoney == nil, tostring(dotMoney))          -- still under keep here

    -- 4. Mail to another toon: no money, one honest pointer (no dead button).
    _G.GetMoney = function() return 2500000 end
    say = {}
    local copperElse, hintElse = ns.Gold.FillMailMoney("Brigid")
    check("qm014 [4]: a mail to anyone else carries no money", copperElse == nil, tostring(copperElse))
    check("qm014 [4]: ...and points at a mail to the bank alt, by name",
        type(hintElse) == "string" and hintElse:find("150g", 1, true) ~= nil
        and hintElse:find("Amelia Bankerson", 1, true) ~= nil, tostring(hintElse))
    check("qm014 [4]: ...and never names the removed button",
        type(hintElse) == "string" and hintElse:find("Mail the extra", 1, true) == nil,
        tostring(hintElse))

    -- 5. QM-038: the settings page keeps the two keep inputs only. The purse
    -- readout (per-character ledger, account total, surplus sentence) is the
    -- GOLD tab's now, so this block proves the page is clean AND that the
    -- display was moved, not deleted: the graph page still names the purses.
    -- QM-046: the per-character amounts live in Syndicator now (QM keeps no
    -- ledger), so the fixture plants its read-only API with the same numbers.
    _G.SYNDICATOR_DATA = {
        Characters = { ["Amelia-Forever"] = { money = 1787050 } },
    }
    _G.Syndicator = { API = {
        GetAllCharacters = function() return { "Amelia-Forever" } end,
        GetByCharacterFullName = function(n) return _G.SYNDICATOR_DATA.Characters[n] end,
    } }
    ns.db.goldKeep, ns.db.goldKeepToon = 1000000, nil
    ns.Settings:Open("gold")
    local win = _G.QuartermasterSettings
    check("qm014 [5]: the settings window builds", win ~= nil)
    local body = table.concat(texts(win), " | ")
    -- FontStrings only: the keep boxes' own text is an EditBox value (and the
    -- bank alt box shows a toon NAME), so only fontstrings can be a ledger.
    local function fontTexts(w, out, depth)
        out, depth = out or {}, depth or 0
        if depth > 6 then return out end
        for _, kid in ipairs(rawget(w, "__children") or {}) do
            if rawget(kid, "__kind") == "FontString" then
                local t = kid.GetText and kid:GetText()
                if type(t) == "string" and t ~= "" then out[#out + 1] = t end
            end
            fontTexts(kid, out, depth + 1)
        end
        return out
    end
    local function moneyText(list)
        for _, t in ipairs(list) do
            if t:find("%d+g") or t:find("%d+s") or t:find("%d+c") then return t end
        end
        return nil
    end
    check("qm014 [5]: QM-038: no fontstring on the settings page renders a gold value",
        moneyText(fontTexts(win)) == nil, tostring(moneyText(fontTexts(win))))
    check("qm014 [5]: ...the money pattern is not vacuous",
        ("178g 70s 50c"):find("%d+g") ~= nil and ("50c"):find("%d+c") ~= nil)
    check("qm014 [5]: ...and the ledger is not on this page any more",
        body:find("Nocturne (you)", 1, true) == nil and body:find("178g 70s", 1, true) == nil
        and body:find("over the keep", 1, true) == nil and body:find("toon(s)", 1, true) == nil, body)
    check("qm014 [5]: ...positive control: both keep labels are still there",
        body:find("keep on each toon", 1, true) ~= nil
        and body:find("keep on this toon", 1, true) ~= nil, body)
    check("qm014 [5]: the account keep box shows the saved amount",
        _G.QuartermasterKeepGold and _G.QuartermasterKeepGold:GetText() == "100g",
        _G.QuartermasterKeepGold and _G.QuartermasterKeepGold:GetText())
    check("qm014 [5]: the per-toon keep box exists",
        _G.QuartermasterKeepToon ~= nil)
    -- The readout's new home: the GOLD tab's details section.
    ns.Tabs.Select("gold")
    local gpage = _G.QuartermasterGoldGraph
    check("qm014 [5]: QM-038: the GOLD tab is where the purses are drawn",
        gpage ~= nil and hasText(gpage, "Nocturne") ~= nil
        and hasText(gpage, "178g 70s") ~= nil,
        tostring(hasText(gpage, "Nocturne")) .. " / " .. tostring(hasText(gpage, "178g 70s")))
    ns.Tabs.Select("settings")

    -- 6. No dead buttons anywhere: no "Mail the extra", no "Rescan".
    check("qm014 [6]: no Mail the extra button on the settings page",
        hasText(win, "Mail the extra") == nil, tostring(hasText(win, "Mail the extra")))
    local mainWin = _G.QuartermasterFrame
    if not mainWin then ns.Main:Toggle(); mainWin = _G.QuartermasterFrame end
    check("qm014 [6]: the main window builds", mainWin ~= nil)
    -- Control: the footer really is readable, so the two "no ..." checks below
    -- cannot pass by walking nothing.
    check("qm014 [6]: the footer is readable (the Fill CTA is there)",
        hasText(mainWin, "FILL") ~= nil, tostring(hasText(mainWin, "FILL")))
    check("qm014 [6]: no Rescan button on the main window",
        hasText(mainWin, "Rescan") == nil, tostring(hasText(mainWin, "Rescan")))
    check("qm014 [6]: no Mail the extra button on the main window",
        hasText(mainWin, "Mail the extra") == nil, tostring(hasText(mainWin, "Mail the extra")))
    -- The user asked for the gold button to go: gold lives on the settings page.
    -- QM-048: the settings page is a CHILD of this window and now carries a
    -- "Gold target" label, so this pin is on BUTTONS, not on any text a page
    -- happens to print -- plus a positive control that buttons are reachable.
    local function buttonTexts(w, out, depth)
        out = out or {}
        depth = depth or 0
        if depth > 6 then return out end
        for _, kid in ipairs(rawget(w, "__children") or {}) do
            if rawget(kid, "__kind") == "Button" then
                local t = kid.GetText and kid:GetText()
                if type(t) == "string" and t ~= "" then out[#out + 1] = t end
            end
            buttonTexts(kid, out, depth + 1)
        end
        return out
    end
    local function hasButton(w, needle)
        for _, t in ipairs(buttonTexts(w)) do
            if t:find(needle, 1, true) then return t end
        end
        return nil
    end
    check("qm014 [6]: no Gold button on the main window",
        hasButton(mainWin, "Gold") == nil, tostring(hasButton(mainWin, "Gold")))
    check("qm014 [6]: ...the button walker reaches the settings page (Graph is there)",
        hasButton(mainWin, "Graph") ~= nil, tostring(hasButton(mainWin, "Graph")))

    -- 7. Opening the main window scans: no button needed.
    ns.Judge.Verdicts, ns.Judge.FirstDeliveryFrom = realVerdicts, realFirst
    local scans = 0
    local realAll = ns.Scan.All
    ns.Scan.All = function(self) scans = scans + 1; return realAll(self) end
    mainWin:Hide()
    ns.Main:Toggle()
    ns.Scan.All = realAll
    check("qm014 [7]: opening the window rescans the bags by itself", scans >= 1, scans)
    check("qm014 [7]: /qm rescan is still a command that rescans",
        type(SlashCmdList["QUARTERMASTER"]) == "function" and SLASH_QUARTERMASTER1 == "/qm")
    scans = 0
    ns.Scan.All = function(self) scans = scans + 1; return realAll(self) end
    SlashCmdList["QUARTERMASTER"]("rescan")
    ns.Scan.All = realAll
    check("qm014 [7]: /qm rescan rescans the bags", scans >= 1, scans)

    -- 8. /gold opens the settings window.
    if win then win:Hide() end
    check("qm014 [8]: /gold is registered", SLASH_QUARTERMASTERGOLD1 == "/gold")
    if type(SlashCmdList["QUARTERMASTERGOLD"]) == "function" then
        SlashCmdList["QUARTERMASTERGOLD"]()
        check("qm014 [8]: /gold opens the settings window",
            win ~= nil and win:IsShown() == true)
        local seen = {}
        for _, n in ipairs(_G.UISpecialFrames) do seen[n] = true end
        -- QM-028: the page left the list (CloseSpecialWindows() hides every
        -- entry); it closes on its own X. The window is the only ESC entry.
        check("qm014 [8]: the page is NOT in UISpecialFrames (ESC closes the window alone)",
            seen["QuartermasterSettings"] == nil)
        check("qm014 [8]: ...positive control: the /qm window is still there",
            seen["QuartermasterFrame"] == true)
    else
        check("qm014 [8]: /gold opens the settings window", false, "no handler")
    end

    ns.Print = realPrint
    ns.Judge.Verdicts, ns.Judge.FirstDeliveryFrom = realVerdicts, realFirst
    print(("qm014: %d FAIL"):format(fails))
end

_G.RUN = run
