-- qm247.lua -- QM-247: the ITEMS page under every tab at a fade below 100 %,
-- and the hover lift / leave drop EASING instead of snapping.
--
-- The player's report (v0.29.47, 2026-12-13, screenshot at FADE 65 %): "the fade
-- doesn't work very well, for some reason the first tab remains visible under
-- every tab. Also include a soft ease in/out for the fading."
--
-- What it has to be, in the pins:
--
--   [1] at fade 0.65 with SETTINGS selected, exactly ONE page is on screen and
--       the ITEMS view that leaked through it is GONE -- asserted on the frames
--       by name, so the next leak is a FAIL and not a screenshot nobody reads
--   [2] every key in Tabs.KEYS owns a page (the key list is pinned, not a count)
--   [3] cycling all four tabs at 0.65 never leaves two pages up, at any step
--   [4] OnEnter eases 0.65 -> 1.00 in the fixture's own steps, monotonically,
--       and lands EXACTLY on 1.00; OnLeave eases back to EXACTLY 0.65; neither
--       touches the save
--   [5] a second OnEnter mid-leave cancels that curve and reverses from the
--       alpha on screen (no jump, no second timer: the token bumped, one step
--       queued)
--   [6] fade 1.00 schedules ZERO timers on hover and on leave
--   [7] the curve is the EASE and not a straight line -- at p = 0.25 / 0.75 the
--       eased alpha differs from the linear one by >= 0.04, pinned on
--       Fade.Ease AND on the fixtures' own steps. The card asked for "at
--       p = 0.5 the eased value differs from linear by >= 0.04", but a
--       smoothstep is EXACTLY 0.5 there -- the midpoint is the one place a
--       linear curve is indistinguishable -- so the quarter points carry that
--       mutant and p = 0.5 stays as the positive control that the curve is
--       symmetric.
--   [8] a HIDDEN window schedules no timer at all on enter or leave (the
--       "no animation while the window is hidden" clause of Part B.3), the
--       [6] shape with every surface down
--
-- Mutants this suite is written to kill (tools/harness/mutate-qm247.py):
--   MA the ease replaced by a straight line -> CAUGHT by [7]
--   MB the leave curve left running when the cursor comes back (no token) ->
--      CAUGHT by [5]
--   MC the summary line back on the window (the 0.29.47 defect) -> CAUGHT by [1]
--   MD the FILL MAIL / REFRESH footer band back on the window (round-1 review
--      finding: unnamed + unpinned, so it reverted green) -> CAUGHT by [1]
--   ME the filter chip row back on the window (same finding) -> CAUGHT by [1]
--   MF the "no animation while the window is hidden" guard deleted -> CAUGHT [8]
--
-- Run AFTER harness.lua (it replaces RUN):
--   node run.js <addonDir> harness.lua qm247.lua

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

--- The client's timer queue, kept here instead of the stub's so a suite can ask
--- TWO questions the stub cannot: how many one-shots are PENDING right now, and
--- which of them belong to the fade's own cadence (0.18 s / 12 steps = 0.015 s).
--- The fade's presence check runs on 0.25 s, so the delay alone tells the two
--- chains apart -- no mock flag, no reading of addon state.
local timers, scheduled = {}, 0
local STEP = 0.18 / 12
local function installTimers()
    timers, scheduled = {}, 0
    override("C_Timer", {
        After = function(delay, fn)
            scheduled = scheduled + 1
            timers[#timers + 1] = { delay = tonumber(delay) or 0, fn = fn }
        end,
    })
end

local function animPending()
    local n = 0
    for _, t in ipairs(timers) do
        if math.abs(t.delay - STEP) < 1e-9 then n = n + 1 end
    end
    return n
end

--- Run ONE queued fade step. Returns false when none is queued.
local function pumpStep()
    for i, t in ipairs(timers) do
        if math.abs(t.delay - STEP) < 1e-9 then
            table.remove(timers, i)
            local ok, err = pcall(t.fn)
            if not ok then out("timer error: " .. tostring(err)) end
            return true
        end
    end
    return false
end

--- Pump the whole curve, answering the alphas it painted, one per step.
local function pumpCurve(limit)
    local seen = {}
    for _ = 1, (limit or 64) do
        if not pumpStep() then break end
        seen[#seen + 1] = _G.FacteurFrame:GetAlpha()
    end
    return seen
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

local function loadFresh(files)
    local ns = {}
    for _, f in ipairs(files) do LoadFile(f, ns) end
    return ns
end

--- A built window at `fade`. The ORDERS flag is on, so the bar is the player's
--- four tabs (ITEMS / ORDERS / STOCK / SETTINGS) and every page in the pins
--- exists. The timer queue is emptied after the build: what the fade's own
--- presence check does is qm243's business, not this suite's.
local function world(files, fade, opts)
    opts = opts or {}
    reset()
    installTimers()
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
    ns.db.flags = ns.db.flags or {}
    ns.db.flags.orders = true
    if fade ~= nil then ns.db.fade = fade end
    ns.Main:Toggle()
    timers = {}
    if opts.tab then ns.Tabs.Select(opts.tab) end
    return ns
end

local function win() return _G.FacteurFrame end

--- The page frame of every tab, by name, pinned literally.
local PAGES = {
    items = "FacteurItemsPage",
    orders = "FacteurOrders",
    stock = "FacteurStock",
    settings = "FacteurSettings",
}

--- The frames the ITEMS view is made of -- the ones the player saw through
--- SETTINGS at 65 %. Pinned by NAME so a future leak has to answer for itself.
--- (The summary line is a named FontString and the stub does not publish those as
--- globals, so it is looked up on the page below.)
---
--- QM-247 round 1: the report names THREE regions, and the first pin only held
--- the list's own frames. The filter chip row and the FILL MAIL / REFRESH footer
--- band were unnamed, so re-parenting either back onto the window restored the
--- 0.29.47 leak with this suite still green. They are named in src now
--- (`FacteurChip<verdict>`, `FacteurFooter`) and pinned here, literally.
-- QM-256: one chip per ROUTE -- stay, bank, de, vend. The auction and look
-- chips are gone (their routes are the BANK and STAY stops), so a re-parent of
-- any remaining chip still restores the leak this suite exists to catch.
local CHIPS = {
    keep       = "FacteurChipkeep",
    mail       = "FacteurChipmail",
    disenchant = "FacteurChipdisenchant",
    vendor     = "FacteurChipvendor",
}
local CHIP_ORDER = { "keep", "mail", "disenchant", "vendor" }

local LEAKED = { "FacteurFilterBox", "FacteurScrollFrame", "FacteurBulkBar", "FacteurFooter" }
for _, v in ipairs(CHIP_ORDER) do LEAKED[#LEAKED + 1] = CHIPS[v] end

--- The summary FontString on the items page, by name.
local function summaryFS()
    local page = _G.FacteurItemsPage
    for _, kid in ipairs(rawget(page, "__children") or {}) do
        if rawget(kid, "__name") == "FacteurSummary" then return kid end
    end
    return nil
end

local function pageOf(key) return _G[PAGES[key]] end

local function shownPages(ns)
    local list = {}
    for _, key in ipairs(ns.Tabs.KEYS) do
        local p = pageOf(key)
        if p and p:IsShown() then list[#list + 1] = key end
    end
    return list
end

--- A child frame's name, for a readable detail line.
local function nameOf(w)
    return rawget(w, "__name") or (w and rawget(w, "__kind")) or "?"
end

--- Is `w` inside `root`'s subtree? (used to prove a leaked frame lives on the
--- items page, and so wears the window's alpha and its hide)
local function inside(w, root)
    local p = rawget(w, "__parent")
    while type(p) == "table" do
        if p == root then return true end
        p = rawget(p, "__parent")
    end
    return false
end

local function monotone(list)
    for i = 2, #list do
        if list[i] < list[i - 1] - EPS then return false, i end
    end
    return true
end

-- ---------------------------------------------------------------- the suite
local function run(files)
    -- ================================================= [1] the leak is gone
    do
        local ns = world(files, 0.65, { tab = "settings" })
        local shown = shownPages(ns)
        check("[1] at fade 0.65 with SETTINGS selected exactly ONE page is on screen",
            #shown == 1 and shown[1] == "settings", table.concat(shown, ","))
        check("[1] ...and it is the SETTINGS page frame itself",
            pageOf("settings") ~= nil and pageOf("settings"):IsShown() == true)
        check("[1] the ITEMS page is hidden (it is a page like the others now)",
            pageOf("items") ~= nil and pageOf("items"):IsShown() == false)
        -- the leaked widgets, by name. IsVisible() is the client's "on screen"
        -- question (shown with every parent); their own flags stay up because
        -- they are only ever hidden by THEIR page going down.
        for _, name in ipairs(LEAKED) do
            local f = _G[name]
            check(("[1] the leaked ITEMS frame %s is not visible under SETTINGS"):format(name),
                f ~= nil and f:IsVisible() == false,
                f and tostring(f:IsVisible()) or "missing")
        end
        check("[1] the leaked summary line is not visible under SETTINGS",
            summaryFS() ~= nil and summaryFS():IsVisible() == false,
            summaryFS() and tostring(summaryFS():IsVisible()) or "missing")
        -- ...and it is hidden because it hangs on the items page: a frame that is
        -- not a child of it could not fade with the window either
        local itemsPage = pageOf("items")
        local onPage, all = 0, #LEAKED + 1
        for _, name in ipairs(LEAKED) do
            if _G[name] and inside(_G[name], itemsPage) then onPage = onPage + 1 end
        end
        if summaryFS() and inside(summaryFS(), itemsPage) then onPage = onPage + 1 end
        check("[1] every ITEMS widget is parented to the items page (so it fades and hides with it)",
            onPage == all, onPage .. "/" .. all)
        check("[1] ...which is a child of the window",
            itemsPage ~= nil and rawget(itemsPage, "__parent") == win())

        -- the three regions the player named, one at a time, so a partial revert
        -- names itself: the chip row, the list, the footer band
        local named = {}
        for _, v in ipairs(CHIP_ORDER) do
            if _G[CHIPS[v]] then named[#named + 1] = CHIPS[v] end
        end
        check("[1] the four filter chips the player saw are all NAMED (stay/bank/de/vend)",
            #named == #CHIP_ORDER, table.concat(named, ","))
        check("[1] ...and the bank chip is absent while the category is switched off",
            _G.FacteurChipbank == nil, tostring(_G.FacteurChipbank))
        check("[1] the footer band the player saw is NAMED and hangs on the items page",
            _G.FacteurFooter ~= nil and inside(_G.FacteurFooter, itemsPage),
            tostring(_G.FacteurFooter))
        check("[1] ...and so does the chip row",
            _G[CHIPS.keep] ~= nil and inside(_G[CHIPS.keep], itemsPage),
            tostring(_G[CHIPS.keep]))
        check("[1] ...(the whole ITEMS view is 8 frames: filter box, list, bulk bar, footer, 4 route chips)",
            #LEAKED == 8, #LEAKED)

        -- the positive control: back on ITEMS the filter row, the chips, the list
        -- and the footer are up again (the bulk bar only appears with a selection,
        -- so it is not part of this control -- the "parented to the page" check above
        -- carries it)
        ns.Tabs.Select("items")
        check("[1] ...positive control: on ITEMS the filter box, the chip row, the list and the footer are visible again",
            _G.FacteurFilterBox:IsVisible() == true and _G.FacteurScrollFrame:IsVisible() == true
            and _G[CHIPS.keep]:IsVisible() == true and _G.FacteurFooter:IsVisible() == true
            and pageOf("items"):IsShown() == true,
            tostring(_G.FacteurFilterBox:IsVisible()) .. "/" .. tostring(_G.FacteurScrollFrame:IsVisible())
            .. "/" .. tostring(_G[CHIPS.keep]:IsVisible()) .. "/" .. tostring(_G.FacteurFooter:IsVisible()))
        check("[1] ...and SETTINGS is down", pageOf("settings"):IsShown() == false)
    end

    -- ================================================ [2] a page per tab key
    do
        local ns = world(files, 0.65)
        check("[2] the tab key list is items/orders/stock/settings",
            table.concat(ns.Tabs.KEYS, ",") == "items,orders,stock,settings",
            table.concat(ns.Tabs.KEYS, ","))
        local missing = {}
        for _, key in ipairs(ns.Tabs.KEYS) do
            local p = pageOf(key)
            if not p then missing[#missing + 1] = key .. ":no-frame" end
            if not ns.Tabs.Select(key) then missing[#missing + 1] = key .. ":no-select" end
            if not ns.Tabs.Info().shown[key] then missing[#missing + 1] = key .. ":not-shown" end
        end
        check("[2] every key in Tabs.KEYS owns a page and selects it",
            #missing == 0, table.concat(missing, ","))
        check("[2] ...including ITEMS, which is the one the report leaked",
            ns.Tabs.Select("items") == true and pageOf("items") ~= nil)
    end

    -- ================================================== [3] cycling the tabs
    do
        local ns = world(files, 0.65, { tab = "items" })
        local steps, bad = 0, {}
        for _, key in ipairs({ "items", "orders", "stock", "settings", "items", "settings", "stock", "orders" }) do
            ns.Tabs.Select(key)
            local shown = shownPages(ns)
            steps = steps + 1
            if #shown ~= 1 or shown[1] ~= key then
                bad[#bad + 1] = ("step %d (%s): %s"):format(steps, key, table.concat(shown, ","))
            end
        end
        check("[3] cycling all four tabs at 0.65 leaves exactly one page up at EVERY step",
            #bad == 0, table.concat(bad, " | "))
        check("[3] ...(8 steps were actually walked)", steps == 8, steps)
    end

    -- ================================================= [4] the eased lift
    do
        local ns = world(files, 0.65)
        local enter = win().__scripts.OnEnter
        local leave = win().__scripts.OnLeave
        check("[4] the window still owns the OnEnter/OnLeave pair",
            type(enter) == "function" and type(leave) == "function")
        check("[4] (the window opens at 0.65, no animation pending)",
            near(win():GetAlpha(), 0.65) and animPending() == 0,
            tostring(win():GetAlpha()) .. " pending=" .. animPending())

        rawset(win(), "__mouseOver", true)
        enter(win())
        check("[4] OnEnter starts a curve and schedules exactly ONE step",
            animPending() == 1 and ns.Fade.State().animating == true, animPending())
        local fwd = pumpCurve()
        check("[4] the lift runs Fade.STEPS steps (12)", #fwd == ns.Fade.STEPS, #fwd)
        check("[4] ...is monotonic from 0.65", monotone(fwd) and fwd[1] >= 0.65, table.concat(fwd, ","))
        check("[4] ...passes through the middle (it is a curve, not a jump to 1.00)",
            #fwd > 4 and fwd[3] < 1.00 and fwd[#fwd] == 1.00, fwd[3] and tostring(fwd[3]) or "-")
        check("[4] ...and lands EXACTLY on 1.00 (no permanent 0.98)",
            win():GetAlpha() == 1.00 and near(ns.Fade.alpha, 1.00), tostring(win():GetAlpha()))
        check("[4] OnEnter never touched the save", near(ns.db.fade, 0.65), tostring(ns.db.fade))
        check("[4] ...and nothing is left pending", animPending() == 0, animPending())

        rawset(win(), "__mouseOver", false)
        leave(win())
        check("[4] OnLeave starts its own curve", animPending() == 1, animPending())
        local back = pumpCurve()
        check("[4] the drop runs Fade.STEPS steps (12)", #back == ns.Fade.STEPS, #back)
        local down = true
        for i = 2, #back do if back[i] > back[i - 1] + EPS then down = false end end
        check("[4] ...falling monotonically back to the saved value", down, table.concat(back, ","))
        check("[4] ...and lands EXACTLY on 0.65", win():GetAlpha() == 0.65 and ns.Fade.alpha == 0.65,
            tostring(win():GetAlpha()))
        check("[4] OnLeave never touched the save either", near(ns.db.fade, 0.65), tostring(ns.db.fade))
    end

    -- ================================== [5] re-enter while the drop is running
    do
        local ns = world(files, 0.65)
        local enter = win().__scripts.OnEnter
        local leave = win().__scripts.OnLeave
        rawset(win(), "__mouseOver", true)
        enter(win())
        pumpCurve()
        check("[5] (the window is at 1.00 after the lift)", near(win():GetAlpha(), 1.00),
            tostring(win():GetAlpha()))

        rawset(win(), "__mouseOver", false)
        leave(win())
        for _ = 1, 3 do pumpStep() end
        local mid = win():GetAlpha()
        check("[5] (the drop is mid-flight: 0.65 < alpha < 1.00)", mid > 0.65 and mid < 1.00,
            tostring(mid))
        local tokenBefore = ns.Fade.State().token

        rawset(win(), "__mouseOver", true)
        enter(win())
        local state = ns.Fade.State()
        check("[5] the second OnEnter bumps the curve's token (the old one is cancelled)",
            state.token > tokenBefore, tostring(tokenBefore) .. " -> " .. tostring(state.token))
        check("[5] ...it reverses from the CURRENT alpha (no jump back to 0.65)",
            near(win():GetAlpha(), mid), tostring(win():GetAlpha()) .. " vs " .. tostring(mid))
        -- A C_Timer cannot be cancelled on this client, so the turn leaves the
        -- cancelled curve's own step queued: exactly one stale entry plus the new
        -- curve's own -- never a second LIVE curve.
        check("[5] ...(one stale step and one live step are queued, no more)",
            animPending() == 2, animPending())
        local alphaBefore, stepBefore = win():GetAlpha(), ns.Fade.State().step
        pumpStep()      -- FIFO: the cancelled curve's step goes first
        check("[5] ...the cancelled step is INERT: it moves neither the alpha nor the curve",
            win():GetAlpha() == alphaBefore and ns.Fade.State().step == stepBefore,
            tostring(win():GetAlpha()) .. " step " .. tostring(ns.Fade.State().step))
        check("[5] ...leaving exactly ONE live step queued (no two timers running a curve)",
            animPending() == 1, animPending())

        -- one step at a time: never two pending, and never a dip towards 0.65
        local rose, pendingMax = {}, 1
        for _ = 1, 32 do
            local p = animPending()
            if p > pendingMax then pendingMax = p end
            if not pumpStep() then break end
            rose[#rose + 1] = win():GetAlpha()
        end
        local up = true
        local prev = mid
        for _, a in ipairs(rose) do
            if a < prev - EPS then up = false end
            prev = a
        end
        check("[5] ...the reversed curve only ever rises from where it turned", up,
            table.concat(rose, ","))
        check("[5] ...and never queues a second step at any point", pendingMax == 1, pendingMax)
        check("[5] ...arriving exactly on 1.00", win():GetAlpha() == 1.00, tostring(win():GetAlpha()))
        check("[5] ...with the save untouched throughout", near(ns.db.fade, 0.65), tostring(ns.db.fade))
    end

    -- ============================= [6] fade 1.00 has nothing to animate
    do
        local ns = world(files, 1.00)
        local before = scheduled
        rawset(win(), "__mouseOver", true)
        win().__scripts.OnEnter(win())
        check("[6] fade 1.00: OnEnter schedules NO timer at all", scheduled == before,
            scheduled - before)
        check("[6] ...the window stays exactly 1.00", win():GetAlpha() == 1.00, tostring(win():GetAlpha()))
        check("[6] ...and no curve is running", ns.Fade.State().animating == false)
        rawset(win(), "__mouseOver", false)
        win().__scripts.OnLeave(win())
        check("[6] fade 1.00: OnLeave schedules NO timer either", scheduled == before,
            scheduled - before)
        check("[6] ...with the save still reading 1.00", ns.Fade.Value() == 1.00, tostring(ns.db.fade))
        check("[6] ...and nothing left in the queue", animPending() == 0, animPending())
    end

    -- =========================================== [7] it is an EASE, not a line
    do
        local ns = world(files, 0.65)
        local F = ns.Fade
        check("[7] the curve is 0.18 s in 12 steps and says so",
            near(F.DURATION, 0.18) and F.STEPS == 12,
            tostring(F.DURATION) .. "s / " .. tostring(F.STEPS))
        local q1, q3 = F.Ease(0.25), F.Ease(0.75)
        check("[7] at p = 0.25 the eased progress is 0.15625 (a line would read 0.25)",
            math.abs(q1 - 0.15625) < 1e-9, tostring(q1))
        check("[7] at p = 0.75 the eased progress is 0.84375 (a line would read 0.75)",
            math.abs(q3 - 0.84375) < 1e-9, tostring(q3))
        check("[7] ...which is >= 0.04 away from a straight line at BOTH quarter points",
            math.abs(q1 - 0.25) >= 0.04 and math.abs(q3 - 0.75) >= 0.04,
            tostring(math.abs(q1 - 0.25)) .. " / " .. tostring(math.abs(q3 - 0.75)))
        -- positive control: p = 0.5 is the ONE place a smoothstep and a line agree,
        -- which is why the card's literal mid-point pin cannot carry mutant MA.
        check("[7] at p = 0.5 the eased progress is exactly 0.5 (the curve is symmetric)",
            F.Ease(0.5) == 0.5, tostring(F.Ease(0.5)))

        -- and the same question asked of the fixture's OWN steps: fade 0.40 gives
        -- the widest swing, so a linear curve lands 0.0562 away at step 3.
        local w = world(files, 0.40)
        rawset(win(), "__mouseOver", true)
        win().__scripts.OnEnter(win())
        local alphas = pumpCurve(3)
        local step3 = alphas[3]
        local p = 3 / w.Fade.STEPS
        local liner = 0.40 + (1.00 - 0.40) * p
        local eased = 0.40 + (1.00 - 0.40) * w.Fade.Ease(p)
        check("[7] the fixture's third step lands on the EASED value, not on the line",
            step3 ~= nil and math.abs(step3 - eased) < 1e-6,
            tostring(step3) .. " vs eased " .. tostring(eased) .. " / linear " .. tostring(liner))
        check("[7] ...(it differs from a linear curve by >= 0.04 there)",
            step3 ~= nil and math.abs(step3 - liner) >= 0.04,
            step3 and tostring(math.abs(step3 - liner)) or "-")
    end

    -- ========================= [8] a hidden window has nothing to animate
    do
        local ns = world(files, 0.65)
        local enter = win().__scripts.OnEnter
        local leave = win().__scripts.OnLeave
        check("[8] (the window is on screen first: the fade has a surface to paint)",
            ns.Fade.Live() == true)
        win():Hide()
        check("[8] (the window is now down: no surface on screen)", ns.Fade.Live() == false)

        -- QM-247 round 1: Part B.3's second clause ("no animation while the window
        -- is hidden") lived in code only -- deleting the guard left this suite green.
        local before = scheduled
        rawset(win(), "__mouseOver", true)
        enter(win())
        check("[8] a HIDDEN window schedules NO timer when the cursor enters",
            scheduled == before, scheduled - before)
        check("[8] ...and starts no curve", ns.Fade.State().animating == false,
            tostring(ns.Fade.State().animating))
        rawset(win(), "__mouseOver", false)
        leave(win())
        check("[8] ...nor when it leaves", scheduled == before, scheduled - before)
        check("[8] ...with nothing queued and the save still reading 0.65",
            animPending() == 0 and near(ns.db.fade, 0.65),
            tostring(ns.Fade.State().alpha) .. " / " .. tostring(ns.db.fade))
    end

    out(("\n%d passed, %d failure(s)"):format(passes, failures))
    if failures > 0 then error("qm247 failures: " .. failures) end
end

_G.RUN = run
