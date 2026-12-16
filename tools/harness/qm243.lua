-- qm243.lua -- QM-243: the FADE slider (how see-through the window is when he is
-- not using it).
--
-- The player's ask (2026-12-13): "add a window fade slider setting in the
-- settings window." What it has to be, in his words and in the pins:
--
--   FADE          [=====|-----]  85%
--
--   [1] the control IS on SETTINGS: a Slider, min 0.40 / max 1.00 / step 0.05,
--       obeying that step while dragged, reading 1.00 on a save that has never
--       written `fade` (absent = opaque, so an existing install draws exactly
--       what 0.29.45 drew -- and nothing is written until he moves it)
--   [2] moving it writes ns.db.fade AND paints the same number on the window
--       (the pair), the label follows -- and a SIDE PANEL built while a fade is
--       set does NOT wear it: QM-250, the player's call, is that a panel is a
--       reading surface, so it stands at 1.00, is not a faded surface at all
--       (surfaces == 1) and its cursor does not lift the window
--   [3] OnEnter lifts to 1.00, OnLeave puts the saved value back and never
--       touches the save; a leave that still has the cursor inside (a mouse-
--       enabled child took the focus) does not drop the lift -- that is the
--       blink the player would otherwise see row to row. The eased lift is
--       asserted on the HANDLER alone: [3a] drains the 0.25 s presence poll and
--       drops its reschedules by DELAY (ease = 0.015 s), so an empty OnEnter
--       cannot be masked by the fallback (QM-248), and [3b] pins that fallback
--       on its own so the poll's promise is still proven.
--   [4] the read clamps: 0.2 (below the floor) is 1.00 and not an error, 0.4 is
--       the floor, 0.87 lands on 0.85, "0.8" is ACCEPTED as 0.8 (the one choice
--       the card allows), "word" and 1.2 are 1.00 -- and a read never rewrites
--       the save
--   [5] the collapsed mark is drawn at 1.0 whatever db.fade says: it is a
--       target, not a window (and it is nobody's child but UIParent's)
--   [6] /fac debug's frames line carries `fade = 0.85`, so a report quotes it
--
-- Mutants this suite is written to kill (tools/harness/mutate-qm243.py):
--   MA the OnEnter handler no longer lifts -> CAUGHT by [3]
--   MB the read skips the clamp -> CAUGHT by [4]
--   MC a panel registers itself AFTER its build (ns.Fade.Watch(FacteurBankPanel))
--      -> CAUGHT by [2]
--
-- Run AFTER harness.lua (it replaces RUN):
--   node run.js <addonDir> harness.lua qm243.lua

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

local EPS = 1e-6
local function near(a, b)
    a, b = tonumber(a), tonumber(b)
    return a ~= nil and b ~= nil and math.abs(a - b) < EPS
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

--- A /reload: every global the addon created is dropped, so a second world is a
--- fresh load rather than a reused window.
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

local LoadFile = _G.LoadFile or function(file, ns)
    local chunk, err = load(file.code, "@" .. file.name)
    if not chunk then error("LOAD error: " .. file.name .. ": SYNTAX " .. tostring(err), 0) end
    local ok, e = pcall(chunk, "Facteur", ns)
    if not ok then error("LOAD error: " .. file.name .. ": " .. tostring(e), 0) end
    return true
end

local function installEmptyBags()
    override("C_Container", {
        GetContainerNumSlots = function() return 0 end,
        GetContainerItemLink = function() return nil end,
        GetContainerItemInfo = function() return nil end,
        PickupContainerItem = function() return nil end,
        SplitContainerItem = function() return nil end,
        UseContainerItem = function() return nil end,
    })
end

local function settle()
    if type(_G.RUN_TIMERS) == "function" then _G.RUN_TIMERS(50) end
end

local function loadFresh(files)
    local ns = {}
    for _, f in ipairs(files) do LoadFile(f, ns) end
    return ns
end

--- A built window. `fade` is what the save carries: nil (the key is never
--- written -- a fresh install), a number, or a string (a hand-edited save).
--- `open` runs Tabs' own path (the player's click), so the page under test is
--- the page the player sees.
local function world(files, fade, opts)
    opts = opts or {}
    reset()
    installEmptyBags()
    override("IsShiftKeyDown", function() return false end)
    override("C_CVar", {
        GetCVar = function(name)
            if name == "uiScale" then return "0.64" end
            return nil
        end,
    })
    local ns = loadFresh(files)
    ns.db.roles = { bank = "Coppergate" }
    if fade ~= nil then ns.db.fade = fade end
    if opts.show ~= false then ns.Main:Toggle() end
    settle()
    if opts.settings then
        ns.Tabs.Show("settings")
        settle()
    end
    return ns
end

local function win() return _G.FacteurFrame end
local function slider() return _G.FacteurFadeSlider end

--- Every FontString under `root` whose text matches `want` (exact or a needle).
local function textsUnder(root, depth, seen, acc)
    depth = depth or 0
    seen = seen or {}
    acc = acc or {}
    if type(root) ~= "table" or seen[root] or depth > 8 then return acc end
    seen[root] = true
    if rawget(root, "__kind") == "FontString" then
        local t = rawget(root, "__text")
        if type(t) == "string" then acc[#acc + 1] = t end
    end
    for _, kid in ipairs(rawget(root, "__children") or {}) do
        textsUnder(kid, depth + 1, seen, acc)
    end
    return acc
end

local function pageTexts(name)
    local f = _G[name]
    return f and textsUnder(f, 0, {}, {}) or {}
end

local function anyText(list, want)
    for _, t in ipairs(list) do
        if t == want then return true end
    end
    return false
end

local function dumpOf(ns)
    local ok, text = pcall(function() return ns.Debug.Build() end)
    return ok and text or nil
end

local function lineOf(text, label)
    if type(text) ~= "string" then return nil end
    return text:match(label .. "%s*: [^\n]*")
end

-- ---------------------------------------------------------------- the suite
local function run(files)
    -- ======================================================== [1] the control
    local ns = world(files, nil, { settings = true })
    local F = ns.Fade
    check("[1] ns.Fade is loaded with the card's range",
        type(F) == "table" and near(F.FLOOR, 0.40) and near(F.CEIL, 1.00) and near(F.STEP, 0.05),
        ("floor=%s ceil=%s step=%s"):format(tostring(F and F.FLOOR), tostring(F and F.CEIL),
            tostring(F and F.STEP)))
    local s = slider()
    check("[1] the slider exists in SETTINGS (a Slider, on the page, on the window)",
        type(s) == "table" and rawget(s, "__kind") == "Slider"
            and rawget(s, "__parent") == _G.FacteurSettings
            and _G.FacteurSettings and rawget(_G.FacteurSettings, "__parent") == win(),
        ("slider=%s parent=%s"):format(tostring(s),
            tostring(s and rawget(s, "__parent") and rawget(s, "__parent").__name)))
    local lo, hi = 0, 0
    if s then lo, hi = s:GetMinMaxValues() end
    check("[1] min 0.40 / max 1.00 / step 0.05 / obey-step-on-drag",
        near(lo, 0.40) and near(hi, 1.00) and near(rawget(s, "__step"), 0.05)
            and rawget(s, "__obey") == true and rawget(s, "__orientation") == "HORIZONTAL",
        ("min=%s max=%s step=%s obey=%s orientation=%s"):format(tostring(lo), tostring(hi),
            tostring(rawget(s, "__step")), tostring(rawget(s, "__obey")),
            tostring(rawget(s, "__orientation"))))
    check("[1] a fresh save reads 1.00: the thumb is at max, the label says 100%",
        near(s and s:GetValue(), 1.00)
            and anyText(pageTexts("FacteurSettings"), "100%")
            and anyText(pageTexts("FacteurSettings"), "FADE"),
        ("value=%s texts=%s"):format(tostring(s and s:GetValue() and (("%%.2f"):format(s:GetValue()))),
            table.concat(pageTexts("FacteurSettings"), "|")))
    check("[1] ...and NOTHING was written to the save by building it (absent = opaque)",
        ns.db.fade == nil and near(win():GetAlpha(), 1.00),
        ("db.fade=%s alpha=%s"):format(tostring(ns.db.fade), tostring(win():GetAlpha())))

    -- ======================================== [2] the pair, and the panels
    local value = s.__scripts and s.__scripts.OnValueChanged
    if value then value(s, 0.85, true) end
    check("[2] moving it writes ns.db.fade = 0.85",
        near(ns.db.fade, 0.85), tostring(ns.db.fade))
    check("[2] ...and paints the SAME number on the window (the pair)",
        near(win():GetAlpha(), 0.85) and near(ns.db.fade, win():GetAlpha()),
        ("db=%s alpha=%s"):format(tostring(ns.db.fade), tostring(win():GetAlpha())))
    check("[2] ...and the label reads the value, not a word",
        anyText(pageTexts("FacteurSettings"), "85%")
            and not anyText(pageTexts("FacteurSettings"), "100%"),
        table.concat(pageTexts("FacteurSettings"), "|"))
    -- a value between two 5 % marks is quantised on the way in, so the thumb,
    -- the label and the save are one number
    if value then value(s, 0.87, true) end
    check("[2] a value off the step (0.87) is saved as 0.85 on every surface",
        near(ns.db.fade, 0.85) and near(win():GetAlpha(), 0.85) and near(s:GetValue(), 0.85),
        ("db=%s alpha=%s thumb=%s"):format(tostring(ns.db.fade), tostring(win():GetAlpha()),
            tostring(s:GetValue())))
    -- the SIDE PANEL: built through the bank panel's own entry (empty bags).
    -- QM-250 (the player's words: "the fading of Facteur's UI should not fade
    -- side panels"): a panel is a reading surface, so it draws at 1.00 whatever
    -- the window's fade says and it is not part of the faded set at all.
    ns.db.flags = { bank = true }
    local built = pcall(ns.BankPanel.Draw)
    local panel = _G.FacteurBankPanel
    check("[2] the bank panel builds and does NOT wear the window's fade",
        built and type(panel) == "table" and near(panel:GetAlpha(), 1.00) and F.Surfaces() == 1,
        ("built=%s panel=%s alpha=%s surfaces=%s"):format(tostring(built), tostring(panel),
            tostring(panel and panel:GetAlpha()), tostring(F.Surfaces())))
    -- the cursor over the PANEL is not over the WINDOW: the window keeps its
    -- saved value (0.60, never the lifted 1.00) and the panel stays at 1.00.
    -- This is also the pin on `Fade.Over()` reading the window's own rectangle.
    rawset(win(), "__mouseOver", false)
    if panel then rawset(panel, "__mouseOver", true) end
    if value then value(s, 0.60, true) end
    check("[2] ...and does not follow the next move (window 0.60, panel 1.00, the panel never lifts it)",
        near(win():GetAlpha(), 0.60) and panel ~= nil and near(panel:GetAlpha(), 1.00)
            and F.Over() == false,
        ("window=%s panel=%s over=%s"):format(tostring(win():GetAlpha()),
            tostring(panel and panel:GetAlpha()), tostring(F.Over())))
    if panel then rawset(panel, "__mouseOver", false) end

    -- ================================================== [3] hover and leave
    local enter = win().__scripts and win().__scripts.OnEnter
    local leave = win().__scripts and win().__scripts.OnLeave
    check("[3] the window has its own OnEnter/OnLeave pair (no OnUpdate anywhere)",
        type(enter) == "function" and type(leave) == "function"
            and win().__scripts.OnUpdate == nil,
        ("enter=%s leave=%s onupdate=%s"):format(tostring(type(enter)), tostring(type(leave)),
            tostring(win().__scripts.OnUpdate)))
    -- QM-247: the lift and the drop EASE now (0.18 s, 12 C_Timer steps), so a
    -- check that wants the ARRIVED alpha pumps the client's own timer queue to
    -- the end of the curve first. The pin is unchanged: it ends at exactly 1.00
    -- on the way in and exactly 0.60 on the way out. The cursor is put INSIDE the
    -- window first: OnEnter and IsMouseOver are the same fact in the client, and
    -- a fixture where they disagree lets the presence check reverse the curve.
    --
    -- QM-248: this must be the HANDLER's own lift. `Fade.Sync` arms a 0.25 s
    -- presence poll that reads `Fade.Over()` and sets `hovering` ITSELF, so a
    -- fixture that just pumps the queue passed this check with `OnEnter` EMPTIED
    -- -- that is how `mutate-qm243.py` MA survived on 0.29.48 while the window in
    -- game stopped getting brighter under the mouse. The two chains are told
    -- apart by their DELAY (ease = 0.18/12 = 0.015 s, presence = 0.25 s): for
    -- this subcase the queue keeps the ease's one-shots and DROPS the poll, so
    -- the only route to 1.00 left for the assertion below is Fade.Hover(true).
    -- The filter keys on "slower than any ease step" rather than on 0.25 exactly:
    -- move the presence cadence and the BASELINE goes red (loud) instead of MA
    -- going green again (silent).
    local realAfter = _G.C_Timer.After
    local easeSteps, presenceDropped = 0, 0
    _G.C_Timer.After = function(delay, fn)
        if (tonumber(delay) or 0) > 0.05 then
            presenceDropped = presenceDropped + 1      -- the poll: not this subcase
            return
        end
        easeSteps = easeSteps + 1                      -- the ease's own step
        return realAfter(delay, fn)
    end
    -- drain what is already queued with the cursor OUTSIDE: the poll armed by the
    -- slider move above fires once (no change) and its reschedule is dropped, so
    -- nothing is in flight when the handler is called.
    rawset(win(), "__mouseOver", false)
    settle()
    check("[3] (a) nothing lifts the window before the handler runs (the fallback poll is drained)",
        near(win():GetAlpha(), 0.60) and near(F.Alpha(), 0.60) and presenceDropped >= 1,
        ("alpha=%s want=%s presence_dropped=%s"):format(tostring(win():GetAlpha()),
            tostring(F.Alpha()), tostring(presenceDropped)))
    rawset(win(), "__mouseOver", true)
    if enter then enter(win()) end
    local curve = F.State()
    check("[3] OnEnter SCHEDULES the eased lift (one 0.015 s step queued, the poll stays out)",
        curve.animating == true and easeSteps == 1 and near(win():GetAlpha(), 0.60),
        ("animating=%s steps=%s alpha=%s"):format(tostring(curve.animating),
            tostring(easeSteps), tostring(win():GetAlpha())))
    _G.RUN_TIMERS(1)                                   -- ONE step of the curve
    local mid = win():GetAlpha()
    check("[3] ...its first step lands strictly inside the curve (it EASES, never snaps)",
        mid > 0.60 + 1e-6 and mid < 1.00 - 1e-6,
        ("mid=%.4f between 0.60 and 1.00"):format(mid))
    settle()                                           -- the rest of the curve
    check("[3] OnEnter lifts the window to 1.00 (the panel stays 1.00) and leaves the save alone",
        near(win():GetAlpha(), 1.00) and panel ~= nil and near(panel:GetAlpha(), 1.00)
            and near(ns.db.fade, 0.60),
        ("window=%s panel=%s db=%s"):format(tostring(win():GetAlpha()),
            tostring(panel and panel:GetAlpha()), tostring(ns.db.fade)))
    _G.C_Timer.After = realAfter                       -- the poll is real again
    -- the child-focus guard: a row (or the slider) takes the mouse focus and the
    -- window's OnLeave fires while he is still IN it -- that is not a leave
    rawset(win(), "__mouseOver", true)
    if leave then leave(win()) end
    settle()
    check("[3] a leave with the cursor still inside does NOT drop the lift",
        near(win():GetAlpha(), 1.00),
        ("window=%s over=%s"):format(tostring(win():GetAlpha()), tostring(rawget(win(), "__mouseOver"))))
    rawset(win(), "__mouseOver", false)
    if leave then leave(win()) end
    settle()
    check("[3] OnLeave restores the saved value (0.60) and does not clobber db.fade",
        near(win():GetAlpha(), 0.60) and near(ns.db.fade, 0.60),
        ("window=%s db=%s"):format(tostring(win():GetAlpha()), tostring(ns.db.fade)))
    -- QM-248 (3b): the FALLBACK keeps its own promise -- a cursor that arrived
    -- without an OnEnter (a mouse-enabled child took the focus) is lifted by the
    -- 0.25 s presence poll alone. This is the path that masked MA, so it is
    -- pinned here, separately; it also proves the [3a] filter was RESTORED
    -- (a leaked filter would leave the window at 0.60 and fail this check).
    rawset(win(), "__mouseOver", false)
    F.Set(0.60)              -- the player's own writer: re-arms the poll
    settle()                 -- one poll with the cursor outside: nothing to do
    local beforePoll = win():GetAlpha()
    rawset(win(), "__mouseOver", true)
    settle()                 -- the poll fires; `enter` is NEVER called here
    check("[3] a cursor that arrived with no OnEnter is lifted by the presence poll (panel still 1.00)",
        near(beforePoll, 0.60) and near(win():GetAlpha(), 1.00)
            and panel ~= nil and near(panel:GetAlpha(), 1.00) and near(ns.db.fade, 0.60),
        ("before=%s after=%s panel=%s db=%s"):format(tostring(beforePoll),
            tostring(win():GetAlpha()), tostring(panel and panel:GetAlpha()),
            tostring(ns.db.fade)))

    -- ==================================================== [4] the read clamps
    local function reads(fade)
        local w = world(files, fade, { show = false })
        local okv, v = pcall(w.Fade.Value)
        return okv, v, w
    end
    local okv, v = reads(0.2)
    check("[4] a save with fade = 0.2 reads 1.00 and does not error",
        okv and near(v, 1.00), ("ok=%s value=%s"):format(tostring(okv), tostring(v)))
    local _, atFloor = reads(0.4)
    check("[4] the floor itself (0.4) is kept, not clamped away", near(atFloor, 0.40),
        tostring(atFloor))
    local _, offStep = reads(0.87)
    check("[4] 0.87 lands on the slider's own step (0.85)", near(offStep, 0.85), tostring(offStep))
    local _, str = reads("0.8")
    check("[4] a quoted number (\"0.8\") is ACCEPTED as 0.8 -- the card's one choice",
        near(str, 0.80), tostring(str))
    local _, word = reads("word")
    check("[4] a word reads 1.00", near(word, 1.00), tostring(word))
    local _, over = reads(1.2)
    check("[4] above the ceiling (1.2) reads 1.00", near(over, 1.00), tostring(over))
    local _, missing = reads(nil)
    check("[4] a missing key reads 1.00", near(missing, 1.00), tostring(missing))
    -- a read never rewrites the save: the clamp is the answer, not a migration
    local wBad = world(files, 0.2, { show = false })
    local okRead, readErr = pcall(function()
        wBad.Fade.Value()
        wBad.Fade.Apply()
    end)
    check("[4] ...and the read leaves the hand-edited save alone (no silent rewrite)",
        okRead and near(wBad.db.fade, 0.2),
        ("ok=%s err=%s db=%s"):format(tostring(okRead), tostring(readErr), tostring(wBad.db.fade)))

    -- =================================================== [5] the collapse mark
    local wMark = world(files, 0.50, { show = false })
    wMark.Main:Build()
    settle()
    wMark.Main.ShowCollapse()
    local mark = _G.FacteurCollapseButton
    check("[5] the collapsed mark is drawn at 1.0 whatever db.fade says",
        type(mark) == "table" and mark:IsShown() and near(mark:GetAlpha(), 1.00)
            and near(wMark.db.fade, 0.50),
        ("mark=%s shown=%s alpha=%s db=%s"):format(tostring(mark),
            tostring(mark and mark:IsShown()), tostring(mark and mark:GetAlpha()),
            tostring(wMark.db.fade)))
    check("[5] ...and it is not one of the faded surfaces (it hangs off UIParent)",
        rawget(mark, "__parent") == _G.UIParent and wMark.Fade.Surfaces() == 1,
        ("parent=%s surfaces=%s"):format(
            tostring(mark and rawget(mark, "__parent") and rawget(mark, "__parent").__name),
            tostring(wMark.Fade.Surfaces())))

    -- ======================================================= [6] /fac debug
    local wDbg = world(files, 0.85)
    local line = lineOf(dumpOf(wDbg), "frames")
    check("[6] /fac debug's frames line carries `fade = 0.85`",
        has(line, "fade = 0.85"), tostring(line))
    local wOpaque = world(files, nil)
    local lineOpaque = lineOf(dumpOf(wOpaque), "frames")
    check("[6] ...and 1.00 when the save never wrote it",
        has(lineOpaque, "fade = 1.00"), tostring(lineOpaque))
    out("QM243 debug: " .. tostring(line))

    out(("\n%d passed, %d failure(s)"):format(passes, failures))
    if failures > 0 then error("qm243 failures: " .. failures) end
end

_G.RUN = run
