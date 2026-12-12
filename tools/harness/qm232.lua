-- qm232.lua -- QM-232: the resize path is a KILL SWITCH, off by default.
--
-- The player's instruction (2026-12-12): "Disable resizing altogether for now,
-- it's buggy af." QM-197's resize surface (the grip, StartSizing, the client
-- bounds, the derived-width layout) stays in the code -- it is off, not deleted
-- -- and ONE flag brings it back:
--
--   /run FacteurDB.flags = FacteurDB.flags or {}; FacteurDB.flags.resize = true
--   then /reload
--
-- This suite pins the switch from both sides. The rule being defended: with the
-- flag absent or false there is NO path to a size -- not a hidden grip, not a
-- disabled button, nothing that exists and eats mouse -- and the window stays
-- at WIN_W x WIN_H whatever any other state says. With it true, QM-197/QM-230
-- behave exactly as they did in v0.29.40 (those pins stay green in ux1 [18],
-- tabs [3] and qm230, each of which now opens its window with the flag on).
--
--   [1] OFF (flag absent): no FacteurResizeGrip frame AT ALL, the window is
--       620x560 after the layout pass, a stray SetSize is put straight back
--       and named, and no client bounds were ever stated
--   [2] OFF with an explicit `false`: same answer -- only `true` re-enables
--   [3] OFF with a flags TABLE that has no `resize` key at all -- the shape of
--       every install that ever toggled orders/bank/recorder. This is the case
--       an AucOn-style `flags.resize ~= false` (default ON) gets wrong, so it
--       gets its own world
--   [4] ON: grip exists, sits above the pages, StartSizing("BOTTOMRIGHT") on
--       drag start, bounds stated (620x560), the QM-230 wedge is still three
--       bars, a larger size is accepted and the layout follows
--   [5] FLIP to OFF mid-session: a live ON window already at 820x700 (the state
--       a player is in when they set the flag false) is re-derived at 620x560,
--       content 592, by the next layout pass -- the live size is never measured
--       while the switch is off; the already-built grip stays until /reload and
--       a stray SetSize snaps back
--   [6] a fresh load after a resized session opens at 620x560 with no grip --
--       no size is saved anywhere, so nothing is restored
--   [7] /fac debug leads with `off (flag)` and drags=0 in OFF mode
--   [8] /fac debug keeps v0.29.40's whole resize line in ON mode
--   [9] the ITEMS and STOCK pages derive the same widths as v0.29.40 in both
--       modes (592 content, 594 stock table) -- the switch moves no page
--
-- Run AFTER harness.lua (it replaces RUN):
--   node run.js <addonDir> harness.lua qm232.lua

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
local scaleCvar = "1"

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

--- A /reload: every global the addon created is dropped, so a second world is
--- a fresh load, not a reused frame. That is what makes [4] an honest test of
--- "a session that resized comes back at the default".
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

local function loadFresh(files)
    local ns = {}
    for _, f in ipairs(files) do LoadFile(f, ns) end
    return ns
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

--- The client runs its C_Timer callbacks; the stub queues them, so a suite
--- drains the queue exactly as the frame would (the coalesced layout pass).
local function settle()
    if type(_G.RUN_TIMERS) == "function" then _G.RUN_TIMERS(50) end
end

--- A built window. `flag` is what ns.db.flags.resize reads: nil (the key is
--- never written -- the shape of a fresh install), false (an explicit opt-out)
--- or true (the QM-197 path re-enabled). `flags` replaces the whole table when
--- given, which is how the real installs look: `flags` exists (orders, bank,
--- recorder were toggled at some point) and `resize` is simply not in it.
--- `scale` is set BEFORE the files load because Skin caches the live scale per
--- LOAD.
local function world(files, flag, scale, flags)
    reset()
    scaleCvar = tostring(scale or 1)
    installEmptyBags()
    override("IsShiftKeyDown", function() return false end)
    override("C_CVar", {
        GetCVar = function(name)
            if name == "uiScale" then return scaleCvar end
            return nil
        end,
    })
    local ns = loadFresh(files)
    ns.db.roles = { bank = "Coppergate" }
    if type(flags) == "table" then
        ns.db.flags = {}
        for k, v in pairs(flags) do ns.db.flags[k] = v end
    elseif flag ~= nil then
        ns.db.flags = ns.db.flags or {}
        ns.db.flags.resize = flag and true or false
    end
    ns.Main:Toggle()
    settle()
    return ns
end

local function win() return _G.FacteurFrame end
local function sizeOf(f)
    local w = f and rawget(f, "__w")
    local h = f and rawget(f, "__h")
    return tonumber(w), tonumber(h)
end
local function contentW()
    local c = _G.FacteurScrollContent
    return c and tonumber(c:GetWidth()) or nil
end
local function dumpOf(ns)
    local ok, text = pcall(function() return ns.Debug.Build() end)
    return ok and text or nil
end

-- ---------------------------------------------------------------- the suite
local function run(files)
    -- ================================================ 1 OFF: the flag absent
    -- A fresh install: ns.db.flags.resize is never written. This is the state
    -- every player is in after the update, so it is the one that matters.
    local nsOff = world(files, nil, 0.64)
    local winOff = win()
    local riOff = nsOff.Main.resizeInfo
    check("[1] flag absent: NO FacteurResizeGrip frame exists at all",
        rawget(_G, "FacteurResizeGrip") == nil and nsOff.Main.grip == nil,
        ("global=%s Main.grip=%s"):format(tostring(rawget(_G, "FacteurResizeGrip")),
            tostring(nsOff.Main.grip)))
    local ow, oh = sizeOf(winOff)
    -- the card's wording is "the window is WIN_W x WIN_H after ApplyLayout": run
    -- the derivation once by hand (the pass the window runs on a size change),
    -- instead of reading the values the build happened to start with
    nsOff.Main.ApplyLayout()
    check("[1] flag absent: the window is WIN_W x WIN_H (620x560) after ApplyLayout",
        near(ow, 620) and near(oh, 560) and near(riOff.w, 620) and near(riOff.h, 560)
            and near(contentW(), 592) and riOff.layouts == 1,
        ("frame=%sx%s resizeInfo=%sx%s content=%s layouts=%s"):format(tostring(ow), tostring(oh),
            tostring(riOff.w), tostring(riOff.h), tostring(contentW()), tostring(riOff.layouts)))
    check("[1] flag absent: the frame is not resizable and no client bounds were ever stated",
        winOff:IsResizable() == false and rawget(winOff, "__resizeBounds") == nil
            and riOff.bounds == false,
        ("resizable=%s bounds=%s stated=%s"):format(tostring(winOff:IsResizable()),
            tostring(riOff.bounds), tostring(rawget(winOff, "__resizeBounds"))))
    -- a stray size change (another addon, a leftover drag, a probe): the clamp
    -- is the WHOLE size while off, not just the floor, and it says why
    winOff:SetSize(820, 700, winOff)
    settle()
    local sw, sh = sizeOf(winOff)
    check("[1] flag absent: a SetSize to something LARGER is clamped back on the next OnSize",
        near(sw, 620) and near(sh, 560) and near(riOff.w, 620) and near(riOff.h, 560)
            and near(contentW(), 592),
        ("frame=%sx%s resizeInfo=%sx%s content=%s"):format(tostring(sw), tostring(sh),
            tostring(riOff.w), tostring(riOff.h), tostring(contentW())))
    check("[1] ...and the clamp states its reason (never a silent no-op)",
        has(riOff.clamped, "resize off"), tostring(riOff.clamped))
    check("[1] flag absent: no drag was ever counted", riOff.drags == 0, tostring(riOff.drags))

    -- ====================================== 2 OFF: an explicit `false` is OFF
    local nsFalse = world(files, false, 0.64)
    local fw, fh = sizeOf(win())
    check("[2] flag false: only `true` re-enables -- still no grip, still 620x560",
        rawget(_G, "FacteurResizeGrip") == nil and nsFalse.Main.grip == nil
            and near(fw, 620) and near(fh, 560),
        ("grip=%s frame=%sx%s"):format(tostring(rawget(_G, "FacteurResizeGrip")),
            tostring(fw), tostring(fh)))

    -- ============ 3 OFF: a flags TABLE with no `resize` key (a real install)
    -- The switch is `ns.db.flags.resize == true`, NOT ItemIndex.AucOn's
    -- `flags.resize ~= false`. The difference is invisible to [1] and [2] and
    -- shows up exactly here: an install that once toggled orders/bank/recorder
    -- HAS a flags table, but has never written this key -- and a default-ON
    -- reading would hand that player the grip and the old window back.
    local nsOther = world(files, nil, 0.64, { itemindex_auc = true })
    local owin = win()
    nsOther.Main.ApplyLayout()
    local ow2, oh2 = sizeOf(owin)
    local riOther = nsOther.Main.resizeInfo
    check("[3] flags table without a `resize` key: still NO FacteurResizeGrip frame",
        rawget(_G, "FacteurResizeGrip") == nil and nsOther.Main.grip == nil,
        ("global=%s Main.grip=%s"):format(tostring(rawget(_G, "FacteurResizeGrip")),
            tostring(nsOther.Main.grip)))
    check("[3] flags table without a `resize` key: the window is still 620x560 and drags=0",
        near(ow2, 620) and near(oh2, 560) and near(riOther.w, 620) and near(riOther.h, 560)
            and near(contentW(), 592) and riOther.drags == 0,
        ("frame=%sx%s resizeInfo=%sx%s content=%s drags=%s"):format(tostring(ow2), tostring(oh2),
            tostring(riOther.w), tostring(riOther.h), tostring(contentW()),
            tostring(riOther.drags)))

    -- ==================================================== 4 ON: today's path
    local nsOn = world(files, true, 0.64)
    local winOn = win()
    local grip = rawget(_G, "FacteurResizeGrip")
    local function pointsOf(f) return rawget(f, "__pts") or rawget(f, "__points") or {} end
    local firstPt = grip and (pointsOf(grip)[1])
    -- the base stub records SetPoint as { pt = ..., rel = ..., ... }; a suite
    -- that instruments its own __pts list records the bare arguments. Accept
    -- both shapes rather than pin the stub's spelling.
    local firstPtName = firstPt and (firstPt.pt or firstPt[1])
    check("[4] flag true: the grip frame exists, on the window, BOTTOMRIGHT",
        grip ~= nil and nsOn.Main.grip == grip and rawget(grip, "__parent") == winOn
            and firstPtName == "BOTTOMRIGHT",
        ("grip=%s registered=%s parent=%s pt=%s"):format(tostring(grip),
            tostring(grip ~= nil and nsOn.Main.grip == grip),
            tostring(grip and rawget(grip, "__parent") == winOn),
            tostring(firstPtName)))
    check("[4] flag true: the client's floor is stated again (620x560)",
        winOn:IsResizable() == true and (rawget(winOn, "__resizeBounds") or {})[1] == 620
            and (rawget(winOn, "__resizeBounds") or {})[2] == 560,
        ("resizable=%s bounds=%s"):format(tostring(winOn:IsResizable()),
            tostring(rawget(winOn, "__resizeBounds"))))
    -- it must still outrank a page, or the page eats the corner (tabs [3] pins
    -- the same rule; this is the ON-mode half of the switch)
    nsOn.Settings:Open()
    local page = _G.FacteurSettings
    local gl = grip and tonumber(grip:GetFrameLevel()) or 0
    local pl = page and tonumber(page:GetFrameLevel()) or 0
    check("[4] flag true: the grip sits ABOVE the pages", grip ~= nil and page ~= nil and gl > pl,
        ("grip=%s page=%s"):format(tostring(gl), tostring(pl)))
    local riOn = nsOn.Main.resizeInfo
    local dragsBefore = riOn.drags
    local gs = grip and rawget(grip, "__scripts") or {}
    if gs.OnDragStart then gs.OnDragStart(grip) end
    check("[4] flag true: a grip drag starts SIZING from the bottom-right corner",
        type(rawget(winOn, "__sizing")) == "table"
            and rawget(winOn, "__sizing").point == "BOTTOMRIGHT"
            and riOn.drags == dragsBefore + 1,
        ("sizing=%s drags=%s->%s"):format(tostring(type(rawget(winOn, "__sizing"))),
            tostring(dragsBefore), tostring(riOn.drags)))
    -- the engine's step: a larger size is ACCEPTED (no clamp) and the derived
    -- widths follow -- the QM-197 behaviour the switch must not have damaged
    winOn:SetSize(820, 700, winOn)
    settle()
    local nw, nh = sizeOf(winOn)
    check("[4] flag true: a larger size is accepted and the layout follows (820x700, 792 content)",
        near(nw, 820) and near(nh, 700) and near(riOn.w, 820) and near(riOn.h, 700)
            and near(contentW(), 792),
        ("frame=%sx%s resizeInfo=%sx%s content=%s"):format(tostring(nw), tostring(nh),
            tostring(riOn.w), tostring(riOn.h), tostring(contentW())))
    local rows = grip and rawget(grip, "__rows") or {}
    check("[4] flag true: the QM-230 wedge is still three solid bars", #rows == 3, tostring(#rows))

    -- ============ 5 the FLIP: ON window already resized, flag false, NO reload
    -- This is the state [6] alone cannot see: a LIVE frame at 820x700 with the
    -- switch now off, same ns, same frame -- not a rebuild. The only thing that
    -- can put the derivation back at the default is ApplyLayout's OFF branch;
    -- if that branch ever measures frame:GetWidth() instead, `L` follows the
    -- stale 820 (content 792) and the "fixed" window draws the old width.
    local nsFlip = world(files, true, 0.64)
    local winFlip = win()
    local gripFlip = rawget(_G, "FacteurResizeGrip")
    winFlip:SetSize(820, 700, winFlip)
    settle()
    local fw0, fh0 = sizeOf(winFlip)
    check("[5] flip OFF mid-session: the ON world really is live at 820x700 first",
        near(fw0, 820) and near(fh0, 700) and near(contentW(), 792),
        ("frame=%sx%s content=%s"):format(tostring(fw0), tostring(fh0), tostring(contentW())))
    nsFlip.db.flags.resize = false          -- what the player types; NO /reload
    nsFlip.Main.ApplyLayout()
    local riFlip = nsFlip.Main.resizeInfo
    check("[5] flip OFF mid-session: ApplyLayout re-derives at 620x560 over a live 820x700 frame",
        near(riFlip.w, 620) and near(riFlip.h, 560) and near(contentW(), 592),
        ("resizeInfo=%sx%s content=%s frame=%sx%s"):format(tostring(riFlip.w), tostring(riFlip.h),
            tostring(contentW()), tostring(rawget(winFlip, "__w")), tostring(rawget(winFlip, "__h"))))
    check("[5] flip OFF mid-session: the already-built grip stays until /reload (no hot removal)",
        gripFlip ~= nil and rawget(_G, "FacteurResizeGrip") == gripFlip
            and nsFlip.Main.grip == gripFlip,
        tostring(rawget(_G, "FacteurResizeGrip")))
    winFlip:SetSize(900, 760, winFlip)
    settle()
    local fw1, fh1 = sizeOf(winFlip)
    check("[5] flip OFF mid-session: a stray SetSize(900,760) snaps back to 620x560, named",
        near(fw1, 620) and near(fh1, 560) and near(riFlip.w, 620) and near(riFlip.h, 560)
            and near(contentW(), 592) and has(riFlip.clamped, "resize off"),
        ("frame=%sx%s resizeInfo=%sx%s content=%s clamped=%s"):format(tostring(fw1), tostring(fh1),
            tostring(riFlip.w), tostring(riFlip.h), tostring(contentW()), tostring(riFlip.clamped)))

    -- ============ 6 a fresh load after a resized session opens at the default
    -- The code saves NO size (resizeInfo is session-only, db.panelPos carries
    -- point/x/y only), so the honest pin of acceptance 3 is the pair: [5] the
    -- live frame stops being measured the moment the flag is off, and here a
    -- load that follows a resized world opens at 620x560 with no grip.
    local nsBack = world(files, nil, 0.64)
    local bw, bh = sizeOf(win())
    local riBack = nsBack.Main.resizeInfo
    nsBack.Main.ApplyLayout()
    check("[6] a fresh load after a resized session opens at 620x560 with no grip",
        near(bw, 620) and near(bh, 560) and near(riBack.w, 620) and near(riBack.h, 560)
            and near(contentW(), 592) and rawget(_G, "FacteurResizeGrip") == nil,
        ("frame=%sx%s resizeInfo=%sx%s content=%s grip=%s"):format(tostring(bw), tostring(bh),
            tostring(riBack.w), tostring(riBack.h), tostring(contentW()),
            tostring(rawget(_G, "FacteurResizeGrip"))))

    -- ================================================== 7/8 the debug answer
    local dumpOff = dumpOf(nsBack)
    local riLineOff = type(dumpOff) == "string" and dumpOff:match("resize     : [^\n]*") or nil
    check("[7] /fac debug OFF: the resize line leads with `off (flag)`",
        has(riLineOff, "off (flag)"), tostring(riLineOff))
    check("[7] /fac debug OFF: ...and it still carries drags=0 and the window",
        has(riLineOff, "window 620x560") and has(riLineOff, "drags=0")
            and riBack.drags == 0,
        tostring(riLineOff))
    local dumpOn = dumpOf(nsOn)
    local riLineOn = type(dumpOn) == "string" and dumpOn:match("resize     : [^\n]*") or nil
    check("[8] /fac debug ON: v0.29.40's whole resize line is unchanged",
        has(riLineOn, "window 820x700 min 620x560 max 1264x704")
            and has(riLineOn, "resizable=yes bounds=yes grip=yes"),
        tostring(riLineOn))
    -- the two lines verbatim, so a reviewer reads the exact strings instead of
    -- trusting the needles above (qm230 prints its geometry the same way)
    out("QM232 debug OFF: " .. tostring(riLineOff))
    out("QM232 debug ON : " .. tostring(riLineOn))

    -- ============================================ 9 no page moved its numbers
    -- The ITEMS page draws from `L` (window less the 28 px gutter) and STOCK
    -- derives its own column table from the live page width; both must answer
    -- v0.29.40's numbers in EITHER mode, because the switch changes no layout
    -- arithmetic -- it changes whether a size can happen at all. Each mode is a
    -- FRESH load at the default size, so neither reading inherits [4]'s resize.
    local function pageWidths(ns, w)
        w:SetSize(620, 560, w)
        settle()
        ns.Tabs.Select("stock")
        settle()
        local stock = ns.StockUI
        local tableW = stock and type(stock.TableWidth) == "function" and stock.TableWidth() or nil
        ns.Tabs.Select("items")
        settle()
        return tableW, contentW()
    end
    local nsPagesOff = world(files, nil, 0.64)
    local offTable, offContent = pageWidths(nsPagesOff, win())
    local nsPagesOn = world(files, true, 0.64)
    local onTable, onContent = pageWidths(nsPagesOn, win())
    check("[9] STOCK/ITEMS derive v0.29.40's widths in both modes (594 table, 592 content)",
        near(offTable, 594) and near(offContent, 592)
            and near(onTable, 594) and near(onContent, 592),
        ("off table=%s content=%s | on table=%s content=%s"):format(
            tostring(offTable), tostring(offContent), tostring(onTable), tostring(onContent)))

    out(("\n%d passed, %d failure(s)"):format(passes, failures))
    if failures > 0 then error("qm232 failures: " .. failures) end
end

_G.RUN = run
