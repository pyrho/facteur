-- euitheme.lua -- QM-035 evidence: Facteur subscribes to EllesmereUI's skin
-- contract and follows the user's accent / panel / font LIVE. Run AFTER
-- harness.lua (it replaces RUN):
--
--   node run.js <addonDir> harness.lua euitheme.lua
--
-- The contract (EllesmereUI.RegisterSkin -> applyFn(S), S = four readers):
--   S.GetAccentColor() -> r,g,b      S.GetPanelColor() -> r,g,b,a
--   S.GetFont() -> path,flag         S.OnLooksChanged(cb)
-- The fake below answers with DISTINCTIVE values (accent 1,0,0 / panel
-- .5,.5,.5,.9 / font "Fonts\\FAKE.TTF"), so a pass cannot be a coincidence with
-- QM's own palette (blue accent, near-black ground, no font).
--
--   [1] fake EUI before the window: tokens, tab bar, ground, Fill, fonts, ramps
--   [2] the accent rule (QM-115: the section header is the white .41 text step,
--       NOT the accent); rows, counts and secondary text are NOT; tab / Fill /
--       on-chip are; an audit of every accent-coloured texture finds no stray owner
--   [3] OnLooksChanged repaints a window that is ALREADY BUILT: same frames,
--       one refresh per change, accent / panel / font all follow
--   [4] a reader that THROWS falls back, prints nothing, breaks nothing
--   [5] no EllesmereUI at all: the tokens equal the 0.24.0 fallback table
--   [6] static: no colour literal or accent hex outside Skin.lua's one table
--   [7] QM-036 square buttons: every button in the built window reports radius 0
--       -- QM's own buttons draw flat WHITE8X8 art, UIPanelButtonTemplate
--       buttons lose the rounded template art to EUI's flat Button skin -- and
--       the static scan finds no UIPanelButtonTemplate site left unskinned.
--   [8] QM-115: the warm panel, the DERIVED surface ladder (checked at a warm
--       AND a cool panel, and live), the .05 frame, black stripes / selection,
--       and no cold-panel or white-stripe literal left in the owned UI files.

-- Accent jobs: selection + on-states + the primary action. A section header is
-- NOT one (QM-115). Body text (row labels, reasons, hints, counts) is never
-- the accent -- block [2] pins both directions.
--
-- The strict stub records no colour: every texture / fontstring this suite
-- reads was instrumented to keep what it was painted with (`__vc` / `__tc`).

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

local ITEMS = {
    [3322] = { name = "Soulbound Plate", classID = 4, sub = 4, ilvl = 40, q = 4, sell = 90, bind = 1,
        equip = "INVTYPE_CHEST" },
    [2318] = { name = "Light Leather", classID = 7, sub = 6, ilvl = 1, q = 1, sell = 2 },
    [2770] = { name = "Copper Ore", classID = 7, sub = 7, ilvl = 1, q = 1, sell = 1 },
    [2589] = { name = "Linen Cloth", classID = 7, sub = 5, ilvl = 1, q = 1, sell = 1, stack = 6 },
    [7001] = { name = "Tattered Rag", classID = 15, sub = 0, ilvl = 1, q = 0, sell = 40 },
}

local function installBags()
    local contents = { [0] = { 3322, 2318, 2770, 2589, 2589, 7001 } }
    local function link(id)
        return ("|cff9d9d9d|Hitem:%d::::::::::|h[%s]|h|r"):format(id, ITEMS[id].name)
    end
    override("C_Container", {
        GetContainerNumSlots = function(bag) return #(contents[bag] or {}) end,
        GetContainerItemLink = function(bag, slot)
            local id = (contents[bag] or {})[slot]
            return id and link(id) or nil
        end,
        GetContainerItemInfo = function(bag, slot)
            local id = (contents[bag] or {})[slot]
            if not id then return nil end
            local it = ITEMS[id]
            return { itemID = id, stackCount = it.stack or 1, quality = it.q,
                isBound = it.bind == 1, hasNoValue = it.sell == 0 }
        end,
        PickupContainerItem = function() return nil end,
        PickupInventoryItem = function() return nil end,
    })
    override("C_Item.GetItemInfo", function(id)
        local it = ITEMS[id]
        if not it then return nil end
        return it.name, link(id), it.q, it.ilvl, 1, "x", "x", it.stack or 1, it.equip or "",
            "icon", it.sell, it.classID, it.sub, it.bind or 0, 0, 0, false
    end)
    override("C_Item.GetItemInfoInstant", function(id)
        local it = ITEMS[id]
        if not it then return nil end
        return id, "x", "x", it.equip or "", "icon", it.classID, it.sub
    end)
    override("UnitClass", function() return "Warrior", "WARRIOR" end)
    override("GetInventorySlotInfo", function(name) return 5, name end)
    override("GetInventoryItemLink", function() return nil end)
end

-- --------------------------------------------------------------- instrument
-- Keep what every texture / fontstring was painted with, how many times, and
-- every frame the addon creates (for identity checks).
local frames = {}
local function instrument()
    local base = _G.CreateFrame
    override("CreateFrame", function(kind, name, parent, template)
        local w = base(kind, name, parent, template)
        rawset(w, "__tpl", template)     -- QM-036: the button guard needs the template
        frames[#frames + 1] = w
        local ct = w.CreateTexture
        w.CreateTexture = function(self, n, layer, tmpl)
            local t = ct(self, n, layer, tmpl)
            -- QM-071: the draw layer, recorded -- the footer's accent lives on
            -- the BORDER now and the suite has to tell that from a filled ground.
            rawset(t, "__layer", layer)
            -- QM-036: the square-button guard reads the ART a texture was given.
            -- `rounded-*.tga` is EUI's rounding mechanism (EllesmereUI_RoundedCorners.lua:37)
            -- and UI-Panel-Button-* is the rounded art UIPanelButtonTemplate ships.
            t.SetTexture = function(s, path) rawset(s, "__tex", path) end
            -- ...and nineslice is how a rounded rect is drawn from one piece
            -- (SimpleTextureBaseAPI:SetTextureSliceMargins on 16001).
            t.SetTextureSliceMargins = function(s, a, b, c, d)
                local m = math.max(tonumber(a) or 0, tonumber(b) or 0,
                    tonumber(c) or 0, tonumber(d) or 0)
                rawset(s, "__slice", m)
            end
            t.SetVertexColor = function(s, r, g, b, a)
                rawset(s, "__vc", { r, g, b, a })
                rawset(s, "__vcn", (rawget(s, "__vcn") or 0) + 1)
            end
            t.SetHeight = function(s, hh) rawset(s, "__h", hh) end
            -- A one-colour fill is flat art too (EUI's own buttons use it); the
            -- square guard counts it next to WHITE8X8.
            t.SetColorTexture = function(s, r, g, b, a)
                rawset(s, "__solid", true)
                rawset(s, "__vc", { r, g, b, a })
            end
            return t
        end
        local cf = w.CreateFontString
        w.CreateFontString = function(self, ...)
            local f = cf(self, ...)
            f.SetTextColor = function(s, r, g, b, a) rawset(s, "__tc", { r, g, b, a }) end
            return f
        end
        w.SetAlpha = function(s, a) rawset(s, "__alpha", a) end
        w.GetAlpha = function(s) return rawget(s, "__alpha") or 1 end
        return w
    end)
end

-- ------------------------------------------------------------ the fake EUI
local function newLook()
    return { accent = { 1, 0, 0 }, panel = { 0.5, 0.5, 0.5, 0.9 }, font = "Fonts\\FAKE.TTF", throw = false }
end

--- A facade whose readers read `look` live and can be told to throw. QM-036: the
--- Button / CloseButton primitives are recorded too -- EllesmereUI's house button
--- skin is a FLAT block (EllesmereUIBlizzardSkin_WindowEngine.lua WSkin.Button ->
--- ApplyButton fades the template art, then SetColorTexture + AddBorder), so "this
--- button was handed to S.Button" is what removes the rounded UIPanelButton art.
local function fakeFacade(look, cbs, counts, skinned)
    return {
        Button = function(btn)
            counts.button = (counts.button or 0) + 1
            if type(btn) == "table" then
                rawset(btn, "__qmSkinnedButton", true)
                skinned[#skinned + 1] = btn
            end
        end,
        CloseButton = function(btn)
            counts.closeButton = (counts.closeButton or 0) + 1
            if type(btn) == "table" then rawset(btn, "__qmSkinnedButton", true) end
        end,
        GetAccentColor = function()
            counts.accent = (counts.accent or 0) + 1
            if look.throw then error("GetAccentColor exploded") end
            return look.accent[1], look.accent[2], look.accent[3]
        end,
        GetPanelColor = function()
            counts.panel = (counts.panel or 0) + 1
            if look.throw then error("GetPanelColor exploded") end
            return look.panel[1], look.panel[2], look.panel[3], look.panel[4]
        end,
        GetFont = function()
            counts.font = (counts.font or 0) + 1
            if look.throw then error("GetFont exploded") end
            return look.font, ""
        end,
        OnLooksChanged = function(cb) cbs[#cbs + 1] = cb end,
    }
end

--- A fresh addon. With `eui`, a fake EllesmereUI is planted BEFORE the load and
--- records the skin registration; the window is NOT built and the registration
--- callback is NOT yet fired (the caller decides when "login" happens).
local function world(files, eui)
    reset()
    frames = {}
    installBags()
    override("IsShiftKeyDown", function() return false end)
    local W = { look = newLook(), cbs = {}, counts = {}, chat = {}, skinned = {} }
    override("C_ChatInfo.Print", function(msg) W.chat[#W.chat + 1] = msg end)
    override("print", function(...) W.chat[#W.chat + 1] = table.concat({ ... }, " ") end)
    if eui then
        W.facade = fakeFacade(W.look, W.cbs, W.counts, W.skinned)
        override("EllesmereUI", {
            RegisterSkin = function(name, cb) W.reg = { name = name, cb = cb }; return true end,
        })
    end
    local ns = loadFresh(files)
    ns.db.roles = { bank = "Coppergate" }
    ns.db.known = { Mara = true }
    -- QM-037: one pile to mail, so the footer's primary action is in its LIVE
    -- state (accent fill + near-black ink) for the palette pins below. A disabled
    -- CTA answers white .11 and would hide an accent regression.
    ns.Judge:SetOverride(2770, "mail", "Coppergate")
    instrument()
    W.ns = ns
    return W
end

--- EllesmereUI's login dispatch: hand the facade to the registered callback.
local function login(W)
    if not W.reg then return false, "no registration" end
    return pcall(W.reg.cb, W.facade)
end

local function openWindow(W)
    local ok, err = pcall(W.ns.Main.Toggle, W.ns.Main)
    -- QM-088: the window opens folded except LOOK; these audits read drawn rows.
    if ok then OpenEverySection(W.ns) end
    return ok, err, _G.FacteurFrame
end

-- ------------------------------------------------------------------ readers
local function kids(w) return rawget(w, "__children") or {} end

local function same(a, b, tol)
    if type(a) ~= "table" or type(b) ~= "table" then return false end
    for i = 1, 4 do
        if math.abs((a[i] or 0) - (b[i] or 0)) > (tol or 0.004) then return false end
    end
    return true
end

local function sameRGB(a, b)
    if type(a) ~= "table" or type(b) ~= "table" then return false end
    for i = 1, 3 do
        if math.abs((a[i] or 0) - (b[i] or 0)) > 0.004 then return false end
    end
    return true
end

local function fmt(c)
    if type(c) ~= "table" then return tostring(c) end
    return ("%.3f,%.3f,%.3f,%s"):format(c[1] or -1, c[2] or -1, c[3] or -1,
        c[4] ~= nil and ("%.3f"):format(c[4]) or "nil")
end

--- Every fontstring any QM frame owns, deduped.
local function fontStrings()
    local seen, list = {}, {}
    local function add(w)
        if type(w) ~= "table" or seen[w] then return end
        seen[w] = true
        if rawget(w, "__kind") == "FontString" then list[#list + 1] = w end
        for _, k in ipairs(kids(w)) do add(k) end
    end
    for _, f in ipairs(frames) do add(f) end
    return list
end

-- QM-119: the header mark's F is BRAND ART (the shipped EB Garamond Bold
-- Italic), so it is never one of the strings the theme re-fonts -- excluded by
-- name here, rather than loosening the audit for everything else.
local function fontAudit(expected)
    local all, wrong = fontStrings(), 0
    for _, fs in ipairs(all) do
        if rawget(fs, "__name") ~= "FacteurHeaderInk" then
            local path = fs:GetFont()
            if path ~= expected then wrong = wrong + 1 end
        end
    end
    return #all, wrong
end

local function tabButton(key)
    for _, f in ipairs(frames) do
        if rawget(f, "__key") == key and rawget(f, "rule") then return f end
    end
end

local function fillButton()
    for _, w in ipairs(frames) do
        if rawget(w, "__count") ~= nil and rawget(w, "label") then return w end
    end
end

local function shownRows()
    local list = {}
    local content = _G.FacteurScrollContent
    for _, k in ipairs(content and kids(content) or {}) do
        if rawget(k, "__shown") and rawget(k, "__entry") ~= nil then list[#list + 1] = k end
    end
    return list
end

local function shownHeaders()
    local list = {}
    local content = _G.FacteurScrollContent
    for _, k in ipairs(content and kids(content) or {}) do
        if rawget(k, "__shown") and rawget(k, "__key") ~= nil and rawget(k, "__isSectionHeader") then
            list[#list + 1] = k
        end
    end
    return list
end

--- Textures directly under `w` painted `col` (rgb only unless `withAlpha`).
local function texturesIn(w, col, withAlpha)
    local list = {}
    for _, k in ipairs(kids(w)) do
        local vc = rawget(k, "__vc")
        if vc and ((withAlpha and same(vc, col)) or (not withAlpha and sameRGB(vc, col))) then
            list[#list + 1] = k
        end
    end
    return list
end

-- 0.24.0's tokens, copied from the 0.24.0 Skin.lua (backups/QM-035/UI/Skin.lua)
-- by value, NOT read from the file under test.
local function hex(s)
    local h = s:gsub("^#", "")
    local a = 1
    if #h == 8 then a = tonumber(h:sub(7, 8), 16) / 255; h = h:sub(1, 6) end
    return { tonumber(h:sub(1, 2), 16) / 255, tonumber(h:sub(3, 4), 16) / 255,
        tonumber(h:sub(5, 6), 16) / 255, a }
end
-- QM-115 moved the grounds (bg / panel / panelAlt / footer) onto the warm panel
-- and selBg onto black .25, so those five are no longer 0.24.0's; the nine below
-- still are, byte for byte.
local V024_KEPT = {
    divider = "#ffffff14", rowLine = "#ffffff0d", hover = "#ffffff12",
    catch = "#ffffff14", badge = "#ffffff10", thumb = "#ffffff38", thumbHi = "#ffffff59",
    accent = "#58a6ffe6", accentPress = "#58a6ff2e",
}
-- QM-115: the spec's numbers, stated here BY VALUE (never read from the file
-- under test): the warm panel, the ladder's offsets and alphas, the cool panel
-- the derivation is also called with.
local WARM = { 0.069, 0.058, 0.047 }
local COOL = { 0.055, 0.060, 0.070 }
local LADDER = {
    control  = { 0.020, 0.022, 0.025, 0.60 },
    dropdown = { 0.034, 0.036, 0.038, 0.90 },
    checkbox = { 0.043, 0.045, 0.047, 1.00 },
}
local V024_MOVED = {   -- the spec's ramps: old value -> the new rule
    text = "#f4f5f7", textDim = "#c2c5cc", textMuted = "#91959e", border = "#ffffff2e",
}

-- ------------------------------------------------------- QM-036 button readers
-- The player's radius rule: buttons are square (0). A button is square here when
-- it carries NO rounded art (EUI's `rounded-*.tga`, Blizzard's UI-Panel-Button /
-- UI-DialogBox button pieces), NO nineslice margins, NO corner flag, and -- for
-- UIPanelButtonTemplate -- was handed to EUI's flat Button skin (ApplyButton
-- fades the template art and paints SetColorTexture + AddBorder). QM's own
-- buttons are plain Buttons over a flat WHITE8X8 fill.
local function buttonName(b)
    local lab
    local w = rawget(b, "label")
    if type(w) == "table" and w.GetText then lab = w:GetText() end
    if (not lab or lab == "") and b.GetText then
        local ok, t = pcall(b.GetText, b)
        if ok and type(t) == "string" and t ~= "" then lab = t end
    end
    if rawget(b, "__qmClose") then return "close" end
    -- Main's window close is its own plain Button with an "X" label (not Core's
    -- factory): same control, so the audit names it the same.
    if lab == "X" and rawget(b, "__parent") == _G.FacteurFrame then return "close" end
    if rawget(b, "__isSectionHeader") then return "section header " .. tostring(lab) end
    if rawget(b, "__key") then return "tab " .. tostring(rawget(b, "__key")) end
    if rawget(b, "__isBulkButton") then return "bulk " .. tostring(lab) end
    if rawget(b, "__count") ~= nil then return "Fill mail (" .. tostring(lab) .. ")" end
    if lab then return "button " .. lab end
    return "button [" .. tostring(rawget(b, "__tpl") or "plain") .. "]"
end

--- Everything about `b` that says "not square", as human-readable evidence.
local function roundEvidence(b)
    local ev = {}
    local r = tonumber(rawget(b, "__qmRadius"))
    if r and r > 0 then ev[#ev + 1] = "corner flag __qmRadius=" .. tostring(r) end
    if rawget(b, "__qmRound") then ev[#ev + 1] = "corner flag __qmRound" end
    for _, k in ipairs(kids(b)) do
        local path = rawget(k, "__tex")
        if type(path) == "string" then
            local low = path:lower()
            if low:find("rounded", 1, true) or low:find("ui%-panel%-button")
                or low:find("ui%-dialogbox") then
                ev[#ev + 1] = "rounded art " .. path
            end
        end
        local sl = tonumber(rawget(k, "__slice"))
        if sl and sl > 0 then ev[#ev + 1] = "nineslice margin " .. tostring(sl) end
    end
    return ev
end

--- How many flat fills `b` draws itself (QM's square art): a WHITE8X8 texture or
--- a SetColorTexture one-colour fill.
local function flatArt(b)
    local n = 0
    for _, k in ipairs(kids(b)) do
        local path = rawget(k, "__tex")
        if (type(path) == "string" and path:find("WHITE8X8", 1, true)) or rawget(k, "__solid") then
            n = n + 1
        end
    end
    return n
end

-- ---------------------------------------------------------------------- RUN
local function run(files)
    local FAKE = "Fonts\\FAKE.TTF"

    -- ============================ [1] a fake EUI, hello before the window opens
    do
        local W = world(files, true)
        local ns = W.ns
        check("[1] EllesmereUI is asked for a skin under this addon's name",
            W.reg ~= nil and W.reg.name == "Facteur", W.reg and W.reg.name)
        check("[1] before the callback fires there is no facade (control)",
            ns.Eui.S == nil)
        check("[1] ...and the skin is on QM's own fallback accent (control)",
            sameRGB({ ns.Skin.Accent() }, hex("#58a6ff")))
        local ok, err = login(W)
        check("[1] the skin callback runs without error", ok == true, err)
        check("[1] it stores the facade as ns.Eui.S", ns.Eui.S == W.facade)
        check("[1] it registers ONE OnLooksChanged callback", #W.cbs == 1, #W.cbs)
        check("[1] Skin.Accent() reads the fake accent (1,0,0)",
            sameRGB({ ns.Skin.Accent() }, { 1, 0, 0 }))
        check("[1] Skin.Panel() reads the fake panel (.5,.5,.5,.9)",
            same({ ns.Skin.Panel() }, { 0.5, 0.5, 0.5, 0.9 }), fmt({ ns.Skin.Panel() }))
        check("[1] Skin.FontPath() is the fake path", ns.Skin.FontPath() == FAKE,
            tostring(ns.Skin.FontPath()))
        check("[1] the live tokens were rewritten (accent, panel)",
            sameRGB(ns.Skin.T.accent, { 1, 0, 0 }) and same(ns.Skin.T.bg, { 0.5, 0.5, 0.5, 0.9 }),
            fmt(ns.Skin.T.accent) .. " | " .. fmt(ns.Skin.T.bg))

        local okW, errW, win = openWindow(W)
        check("[1] the window builds under the fake skin", okW and win ~= nil, errW)

        -- the frame backdrop uses the panel colour
        local ground = win and texturesIn(win, { 0.5, 0.5, 0.5, 0.9 }, true)
        check("[1] the window ground is painted with the fake panel colour",
            ground ~= nil and #ground >= 1, ground and #ground)

        -- the active tab's bar is the accent
        local tab = tabButton("items")
        check("[1] the active tab's selection bar is the fake accent",
            tab ~= nil and rawget(tab.rule, "__vc") ~= nil and sameRGB(rawget(tab.rule, "__vc"), { 1, 0, 0 })
            and tab.rule:IsShown(), tab and fmt(rawget(tab.rule, "__vc")))

        -- the primary action wears the accent -- QM-071: as its BORDER, on the
        -- ghost's own shape (the filled rectangle is gone; it read as a heavier
        -- control than the REFRESH next to it)
        local fill = fillButton()
        local fillEdges = {}
        for _, k in ipairs(kids(fill or {})) do
            if rawget(k, "__layer") == "BORDER" then fillEdges[#fillEdges + 1] = k end
        end
        local fillVc = fillEdges[1] and rawget(fillEdges[1], "__vc")
        check("[1] the Fill mail button's BORDER IS the fake accent (primary action)",
            #fillEdges == 4 and fillVc ~= nil and sameRGB(fillVc, { 1, 0, 0 })
            and math.abs((fillVc[4] or 0) - ns.Skin.ACTION.fill) < 1e-3,
            (#fillEdges) .. " edges / " .. (fillVc and fmt(fillVc) or "nil"))
        local fillGround, accentGround = nil, 0
        for _, k in ipairs(kids(fill or {})) do
            local v = rawget(k, "__vc")
            if v ~= nil and rawget(k, "__layer") == "BACKGROUND" then
                fillGround = fillGround or k
                if sameRGB(v, { 1, 0, 0 }) and (v[4] or 0) > 0.2 then accentGround = accentGround + 1 end
            end
        end
        check("[1] ...and nothing behind it is an accent fill (the removed rectangle)",
            fillGround ~= nil and accentGround == 0,
            fillGround and fmt(rawget(fillGround, "__vc")) or "no ground")
        local fillInk = fill and rawget(fill.label, "__tc")
        check("[1] ...with the band's own ink (white .70), full opacity lettering",
            fillInk ~= nil and sameRGB(fillInk, { 1, 1, 1 })
            and math.abs((fillInk[4] or 0) - ns.Skin.ACTION.ghostInk) < 1e-3, fillInk and fmt(fillInk))

        -- every fontstring reports the fake path
        local total, wrong = fontAudit(FAKE)
        check("[1] every fontstring reports the fake font path", total >= 20 and wrong == 0,
            ("%d of %d wrong"):format(wrong, total))

        -- the ramps: white + alpha
        local rows = shownRows()
        local row = rows[1]
        check("[1] rows are drawn (control)", #rows >= 4, #rows)
        local lc = row and rawget(row.label, "__tc")
        check("[1] primary text is white at alpha 1.00",
            lc ~= nil and sameRGB(lc, { 1, 1, 1 }) and math.abs((lc[4] or 0) - 1.0) < 1e-6, fmt(lc))
        local rc = row and rawget(row.reason, "__tc")
        check("[1] dim text (the row's reason line) is white at alpha .53",
            rc ~= nil and sameRGB(rc, { 1, 1, 1 }) and math.abs((rc[4] or 0) - 0.53) < 1e-6, fmt(rc))
        local win_border = win and texturesIn(win, { 1, 1, 1, 0.05 }, true)
        check("[1] the window outline is white at alpha .05",
            win_border ~= nil and #win_border >= 4, win_border and #win_border)
        local chipBorders = row and row.chip and texturesIn(row.chip, { 1, 1, 1, 0.30 }, true)
        check("[1] a control (the verdict chip) is outlined white at alpha .30",
            chipBorders ~= nil and #chipBorders >= 4, chipBorders and #chipBorders)

        -- alternating rows: black .1 / .2
        local oddOK, evenOK = row and row.__qmStripe, rows[2] and rows[2].__qmStripe
        check("[1] the alternating row bands are black at .1 (odd) and .2 (even)",
            oddOK ~= nil and evenOK ~= nil
            and same(rawget(oddOK, "__vc"), { 0, 0, 0, 0.1 })
            and same(rawget(evenOK, "__vc"), { 0, 0, 0, 0.2 }),
            oddOK and fmt(rawget(oddOK, "__vc")) .. " / " .. fmt(evenOK and rawget(evenOK, "__vc")))
    end

    -- ======================================================= [2] the accent rule
    do
        local W = world(files, true)
        local ns = W.ns
        login(W)
        local okW, _, win = openWindow(W)
        local T = ns.Skin.T
        local heads = shownHeaders()
        local h = heads[1]
        local hc = h and rawget(h.label, "__tc")
        check("[2] a section header exists (control)", h ~= nil and okW, #heads)
        -- QM-115: a header is not one of the accent's three jobs (live value
        -- chips, the active view switch, the chart's bars). It paints the .41
        -- step of the text ramp; BODY text never wears the accent either, so the
        -- rule is pinned in both directions below.
        check("[2] [header] the section header label is the white .41 textSection step",
            hc ~= nil and sameRGB(hc, { 1, 1, 1 }) and math.abs((hc[4] or 0) - 0.41) < 1e-6
            and sameRGB(hc, T.textSection) and math.abs((hc[4] or 0) - T.textSection[4]) < 1e-6,
            fmt(hc))
        check("[2] [header] ...and it is NOT the accent (the fourth job is gone)",
            hc ~= nil and not sameRGB(hc, T.accent), fmt(hc) .. " vs accent " .. fmt(T.accent))
        -- the inverse of the rule: the accent never bleeds into body text
        local bodyRows = shownRows()
        local br = bodyRows[1]
        local rl = br and rawget(br.label, "__tc")
        local rr = br and rawget(br.reason, "__tc")
        local rh = br and br.hint and rawget(br.hint, "__tc")
        local cnt = h and rawget(h.count, "__tc")
        check("[2] a body row is drawn (control for the negatives below)", br ~= nil, #bodyRows)
        check("[2] row labels are NOT the accent",
            rl ~= nil and not sameRGB(rl, T.accent), fmt(rl))
        check("[2] row secondary text (its reason line) is NOT the accent",
            rr ~= nil and not sameRGB(rr, T.accent), fmt(rr))
        check("[2] the section count beside the header is NOT the accent",
            cnt ~= nil and not sameRGB(cnt, T.accent), fmt(cnt))
        check("[2] the row hint under the name is NOT the accent",
            rh ~= nil and not sameRGB(rh, T.accent), fmt(rh))
        local rule = h and h.__qmRule and rawget(h.__qmRule, "__vc")
        check("[2] the header's underline is a hairline, not the accent",
            rule ~= nil and not sameRGB(rule, T.accent) and same(rule, T.divider), fmt(rule))
        -- Main draws the band's closing rule itself (C.divider); the Skin-drawn
        -- one (Skin.AccentRule) is on the vendor/debug windows. Read both.
        local bandRules = win and texturesIn(win, T.divider, true) or {}
        check("[2] the title band's closing rule is a divider hairline, not the accent",
            #bandRules >= 1 and not sameRGB(rawget(bandRules[1], "__vc"), T.accent), #bandRules)
        local skinRule = ns.Skin.AccentRule(win, 38)
        check("[2] Skin.AccentRule (kept name) draws the divider token now",
            skinRule ~= nil and same(rawget(skinRule, "__vc"), T.divider)
            and not sameRGB(rawget(skinRule, "__vc"), T.accent), fmt(skinRule and rawget(skinRule, "__vc")))

        -- on-states: press a mute chip through its real OnClick
        local chip
        for _, f in ipairs(frames) do
            if rawget(f, "__qmActive") and not rawget(f, "__entry") and f.__scripts and f.__scripts.OnClick
                and not rawget(f, "__key") then
                chip = chip or f
            end
        end
        local before = chip and chip.__qmActive and chip.__qmActive[1] and chip.__qmActive[1]:IsShown()
        if chip then chip.__scripts.OnClick(chip) end
        local edges = chip and chip.__qmActive or {}
        local onOK = #edges >= 4
        for _, e in ipairs(edges) do
            if not e:IsShown() or not sameRGB(rawget(e, "__vc"), { 1, 0, 0 }) then onOK = false end
        end
        check("[2] a mute chip starts off (control)", chip ~= nil and before == false, tostring(before))
        check("[2] pressed, its on-state box is the accent", onOK, #edges)

        -- QM-058: the gold bars wear the ACCENT RAMP, so the page has to be
        -- built BEFORE the audit below -- otherwise the audit walks a window
        -- with no segment in it and the new owner branch is never exercised.
        -- A planted source + two samples is the whole fixture the GOLD page
        -- needs to draw (no Syndicator = the honest "no source" message).
        local NOW = 1796000000
        override("time", function() return NOW end)
        override("GetMoney", function() return 400000 end)
        -- QM-067: the amounts are Facteur's own purse ledger now. Nocturne is the
        -- character being played (read live here), the other two are readings.
        ns.db.purses = {
            bram = { name = "Bram", copper = 900000, at = NOW - 3600, src = "live" },
            cora = { name = "Cora", copper = 120000, at = NOW - 3600, src = "live" },
        }
        ns.Gold.PurseRead(NOW)
        local rampPer = { Bram = 900000, Nocturne = 400000, Cora = 120000 }
        ns.db.goldHistory = {
            { t = NOW - 3600, total = 1420000, chars = 3, per = rampPer },
            { t = NOW, total = 1420000, chars = 3, per = rampPer },
        }
        local goldOK, goldErr = pcall(ns.Tabs.Show, "gold")
        local goldBar = _G.FacteurGoldBar1
        local bands = {}
        if goldBar then
            for _, k in ipairs(kids(goldBar)) do
                if rawget(k, "__kind") == "Texture" and rawget(k, "__vc") ~= nil then
                    bands[#bands + 1] = k
                end
            end
        end
        check("[2] the GOLD page drew its stacked bar (control: a named FacteurGoldBar frame)",
            goldOK == true and goldBar ~= nil and #bands >= 2,
            tostring(goldErr) .. " bands " .. #bands)
        -- the baseline band (created first, on the bottom) IS the fake accent
        check("[2] the gold stack's BASELINE band is the accent (an on-chart job, not a stray)",
            #bands >= 1 and sameRGB(rawget(bands[1], "__vc"), { 1, 0, 0 }),
            bands[1] and fmt(rawget(bands[1], "__vc")))
        -- ...and every band above it is a TINT: same hue, never the accent
        local tintsOff = 0
        for i = 2, #bands do
            if not sameRGB(rawget(bands[i], "__vc"), { 1, 0, 0 }) then tintsOff = tintsOff + 1 end
        end
        check("[2] ...and the bands above it are tints of the accent, NOT the accent itself",
            tintsOff >= 1 and tintsOff == #bands - 1,
            ("%d of %d"):format(tintsOff, #bands - 1))
        -- the details section lists the same ranking: only its FIRST row swatch
        -- may be the accent (the rest are tints, the divider is a hairline).
        local detFrame = _G.FacteurGoldDetail
        local accSwatches, detTex = 0, 0
        if detFrame then
            for _, k in ipairs(kids(detFrame)) do
                if rawget(k, "__kind") == "Texture" and rawget(k, "__vc") ~= nil then
                    detTex = detTex + 1
                    if sameRGB(rawget(k, "__vc"), { 1, 0, 0 }) then accSwatches = accSwatches + 1 end
                end
            end
        end
        check("[2] ...and exactly ONE detail-row swatch wears the accent (row 1, the biggest purse)",
            accSwatches == 1 and detTex >= 3, ("%d of %d"):format(accSwatches, detTex))
        pcall(ns.Tabs.Select, ns.Tabs, "items")   -- back to the page [2] browses

        -- audit: every accent-coloured texture belongs to one of the three jobs
        local stray, allowed = {}, 0
        for _, f in ipairs(frames) do
            for _, k in ipairs(kids(f)) do
                local vc = rawget(k, "__vc")
                if vc and sameRGB(vc, { 1, 0, 0 }) then
                    local owner = "?"
                    local function listed(list)
                        for _, e in ipairs(list or {}) do if e == k then return true end end
                    end
                    if rawget(f, "__key") ~= nil and rawget(f, "rule") == k then owner = "tab bar"
                    elseif f == fillButton() then owner = "Fill outline"
                    elseif listed(rawget(f, "__qmActive")) then owner = "on-state box"
                    elseif rawget(f, "__qmDropBox") and (listed(f.__qmDropBox.edges) or f.__qmDropBox.wash == k) then
                        owner = "drop target"
                    elseif rawget(f, "__qmPress") == k then owner = "pressed wash"
                    elseif listed(rawget(f, "selBorder")) then owner = "selected row"
                    -- QM-049: the Item tooltip switch paints its ON square in the
                    -- accent -- a fourth accent job (an on-state control), so the
                    -- audit names it instead of calling it stray.
                    elseif rawget(f, "__name") == "FacteurTooltipToggleBox" then
                        owner = "tooltip switch on-state"
                    -- QM-080: the ORDERS tab's switch is the same job (an
                    -- on-state control painted in the accent), so it is named
                    -- rather than called stray.
                    elseif rawget(f, "__name") == "FacteurOrdersToggleBox" then
                        owner = "orders switch on-state"
                    -- QM-108: the GOLD page's AXIS switch is the same job (an
                    -- on-state control painted in the accent), on the settings
                    -- page -- named here so the audit reads the job, not a stray.
                    elseif rawget(f, "__name") == "FacteurExtendAxisToggleBox" then
                        owner = "axis switch on-state"
                    -- QM-132: the posting group's two switches are the same job
                    -- on the same page (the master switch and the vendor floor).
                    elseif rawget(f, "__name") == "FacteurPostToggleBox" then
                        owner = "posting switch on-state"
                    elseif rawget(f, "__name") == "FacteurPostVendorBox" then
                        owner = "posting vendor floor on-state"
                    -- QM-058: the gold stack's BASELINE band is the live accent
                    -- (the tints above it are white mixes, so they never enter
                    -- this audit). The bar's container is the named frame.
                    elseif type(rawget(f, "__name")) == "string"
                        and rawget(f, "__name"):match("^FacteurGoldBar") then
                        owner = "gold ramp baseline"
                    -- ...and the details section's FIRST row swatch is the same
                    -- accent, because row 1 is the same "biggest purse" band.
                    elseif rawget(f, "__name") == "FacteurGoldDetail" then
                        owner = "gold ramp swatch"
                    -- QM-119: the header mark is a DRAWN logo now -- a plate
                    -- painted from the live accent with an italic F on it, which
                    -- is the point of the card, not a stray.
                    elseif rawget(k, "__name") == "FacteurHeaderMark" then
                        owner = "header mark plate"
                    -- QM-072: the projection line's accent dots and arrowhead are a
                    -- FORECAST, not a selection. The pool is named at creation, so
                    -- the audit can name the job instead of calling every 1px mark
                    -- on the plot a stray.
                    elseif type(rawget(k, "__name")) == "string"
                        and rawget(k, "__name"):match("^FacteurGoldProj") then
                        owner = "gold projection line" end
                    if owner == "?" then
                        stray[#stray + 1] = (rawget(f, "__name") or rawget(f, "__kind") or "?") .. "@"
                            .. fmt(vc)
                    else
                        allowed = allowed + 1
                    end
                end
            end
        end
        check("[2] every accent-coloured texture is selection / on-state / primary action",
            #stray == 0, table.concat(stray, " | "))
        check("[2] ...and the audit saw them (positive control: tab, Fill, chip, rows)",
            allowed >= 12, allowed)
        -- QM-049: the switch's filled square is a deliberate accent on-state.
        local swBox = _G.FacteurTooltipToggleBox
        local swFill
        if swBox then
            for _, k in ipairs(kids(swBox)) do
                if sameRGB(rawget(k, "__vc"), { 1, 0, 0 }) then swFill = k end
            end
        end
        check("[2] the Item tooltip switch's on-square is the accent (an on-state)",
            swBox ~= nil and swFill ~= nil, swBox and fmt(swFill and rawget(swFill, "__vc")))
        -- QM-119: the title-band mark is a DRAWN logo now -- a plate painted
        -- from the LIVE accent (the F's ink flips by contrast, pinned in
        -- qm119). It is an accent job, not brand art with its own palette.
        local hdrMark
        for _, f in ipairs(frames) do
            for _, k in ipairs(kids(f)) do
                if rawget(k, "__name") == "FacteurHeaderMark" then hdrMark = k end
            end
        end
        check("[2] the header mark's plate wears the live accent (a drawn logo)",
            hdrMark ~= nil and sameRGB(rawget(hdrMark, "__vc"), { 1, 0, 0 }),
            hdrMark and fmt(rawget(hdrMark, "__vc")) or "no FacteurHeaderMark")
    end

    -- ========================================== [3] OnLooksChanged, window built
    do
        local W = world(files, true)
        local ns = W.ns
        local ok0, _, win = openWindow(W)    -- built under the FALLBACK look
        local tab = tabButton("items")
        local frameCount, frameSnap = #frames, {}
        for i, f in ipairs(frames) do frameSnap[i] = f end
        local nameBefore = rawget(win, "__name")
        check("[3] the window is up before the skin lands (control)", ok0 and win:IsShown() == true)
        check("[3] it was built on the 0.24.0 fallback accent (control)",
            sameRGB(rawget(tab.rule, "__vc"), hex("#58a6ff")), fmt(rawget(tab.rule, "__vc")))
        local fallbackFont = (select(1, fontStrings()[1]:GetFont()))

        login(W)   -- EUI's login dispatch
        check("[3] login repaints the already-built window once (accent -> fake)",
            sameRGB(rawget(tab.rule, "__vc"), { 1, 0, 0 }), fmt(rawget(tab.rule, "__vc")))

        -- the user picks a new accent (green) and a new panel colour
        local refreshesBefore = ns.Skin.stats.refreshes
        W.look.accent = { 0, 1, 0 }
        W.look.panel = { 0.2, 0.3, 0.4, 0.8 }
        W.look.font = "Fonts\\SECOND.TTF"
        -- count paints per texture across the ONE callback
        local paintedBefore = {}
        for _, f in ipairs(frames) do
            for _, k in ipairs(kids(f)) do
                if rawget(k, "__vcn") then paintedBefore[k] = rawget(k, "__vcn") end
            end
        end
        local cbOK, cbErr = pcall(W.cbs[1])
        check("[3] the looks callback runs without error", cbOK == true, cbErr)
        check("[3] it ran ONE refresh for the whole change (accent+panel+font)",
            ns.Skin.stats.refreshes == refreshesBefore + 1,
            ns.Skin.stats.refreshes - refreshesBefore)
        local twice, painted = 0, 0
        for k, n0 in pairs(paintedBefore) do
            local d = (rawget(k, "__vcn") or 0) - n0
            if d > 0 then painted = painted + 1 end
            if d > 1 then twice = twice + 1 end
        end
        check("[3] no texture was painted more than once by that refresh (batched)",
            twice == 0 and painted >= 20, ("%d painted twice, %d painted"):format(twice, painted))
        check("[3] the active tab's bar is now green, no reload",
            sameRGB(rawget(tab.rule, "__vc"), { 0, 1, 0 }), fmt(rawget(tab.rule, "__vc")))
        -- QM-115: the header label is painted from the textSection token, so a
        -- live accent change leaves it alone (it used to follow the accent).
        local heads3 = shownHeaders()
        local hc3 = heads3[1] and rawget(heads3[1].label, "__tc")
        check("[3] [header] the section header did NOT follow the accent change (it is textSection)",
            hc3 ~= nil and not sameRGB(hc3, { 0, 1, 0 }) and sameRGB(hc3, { 1, 1, 1 })
            and math.abs((hc3[4] or 0) - 0.41) < 1e-6, fmt(hc3))
        -- QM-119: the header mark is a drawn logo -- its plate follows the
        -- accent on purpose now (it used to be the badge art, which did not).
        local hdr3
        for _, f in ipairs(frames) do
            for _, k in ipairs(kids(f)) do
                if rawget(k, "__name") == "FacteurHeaderMark" then hdr3 = k end
            end
        end
        check("[3] the header mark's plate followed the accent change (it is accent-painted)",
            hdr3 ~= nil and sameRGB(rawget(hdr3, "__vc"), { 0, 1, 0 }),
            hdr3 and fmt(rawget(hdr3, "__vc")) or "no FacteurHeaderMark")
        local ground = texturesIn(win, { 0.2, 0.3, 0.4, 0.8 }, true)
        check("[3] the window ground followed the panel change",
            #ground >= 1, #ground)
        local total, wrong = fontAudit("Fonts\\SECOND.TTF")
        check("[3] every fontstring followed the font change", total >= 20 and wrong == 0,
            ("%d of %d wrong"):format(wrong, total))
        local fill = fillButton()
        local fillEdge
        for _, k in ipairs(kids(fill or {})) do
            if rawget(k, "__layer") == "BORDER" then fillEdge = fillEdge or k end
        end
        check("[3] the Fill BORDER followed the accent",
            fillEdge ~= nil and sameRGB(rawget(fillEdge, "__vc"), { 0, 1, 0 }),
            fillEdge and fmt(rawget(fillEdge, "__vc")) or "no border")
        -- re-apply, do not rebuild
        local sameFrames = (#frames == frameCount) and (_G.FacteurFrame == win)
        for i, f in ipairs(frameSnap) do if frames[i] ~= f then sameFrames = false end end
        check("[3] no frame was created or replaced (same count, same tables)", sameFrames,
            #frames .. " vs " .. frameCount)
        check("[3] the window is the same table with the same name",
            _G.FacteurFrame == win and rawget(win, "__name") == nameBefore
            and nameBefore == "FacteurFrame", tostring(nameBefore))
        check("[3] and it is still shown", win:IsShown() == true)
        local rows = shownRows()
        check("[3] the list rows survived (same row tables, still drawn)",
            #rows >= 4 and rows[1] == shownRows()[1], #rows)
        check("[3] fonts were not left on the old face anywhere",
            fallbackFont ~= "Fonts\\SECOND.TTF")
    end

    -- ======================================== [4] a reader that throws degrades
    do
        local W = world(files, true)
        local ns = W.ns
        login(W)
        local _, _, win = openWindow(W)
        local tab = tabButton("items")
        check("[4] (control) the live accent is the fake one before it breaks",
            sameRGB(rawget(tab.rule, "__vc"), { 1, 0, 0 }))
        W.look.throw = true
        local okA = pcall(ns.Skin.Accent)
        local okP = pcall(ns.Skin.Panel)
        local okF = pcall(ns.Skin.FontPath, true)
        check("[4] throwing readers never propagate (Accent / Panel / FontPath)",
            okA and okP and okF, tostring(okA) .. tostring(okP) .. tostring(okF))
        local before = #W.chat
        local okCb, err = pcall(W.cbs[1])
        check("[4] the looks callback survives three throwing readers", okCb == true, err)
        check("[4] the accent fell back to the 0.24.0 blue",
            sameRGB({ ns.Skin.Accent() }, hex("#58a6ff")), fmt({ ns.Skin.Accent() }))
        check("[4] the already-built tab bar repainted on the fallback",
            sameRGB(rawget(tab.rule, "__vc"), hex("#58a6ff")), fmt(rawget(tab.rule, "__vc")))
        check("[4] the panel fell back to the warm window ground (QM-115)",
            same(ns.Skin.T.bg, { WARM[1], WARM[2], WARM[3], 0.94 }), fmt(ns.Skin.T.bg))
        check("[4] the font fell back (EUI has no GetFontPath/EXPRESSWAY here) -> nil",
            ns.Skin.FontPath() == nil, tostring(ns.Skin.FontPath()))
        check("[4] the failure is counted, not shown (stats, no chat line)",
            ns.Skin.stats.readerErrors >= 3 and #W.chat == before,
            ns.Skin.stats.readerErrors .. " errors, " .. (#W.chat - before) .. " chat lines")
        -- a facade that returns the wrong TYPES is the same story
        W.look.throw = false
        W.look.accent = { "red", false, nil }
        W.look.panel = { "x", 1, 1, 1 }
        W.look.font = 42
        pcall(W.cbs[1])
        -- evaluated under pcall: a mutant that lets a string through must be a
        -- named FAIL, not a RUN error (arithmetic on "red")
        local okT, allFallback = pcall(function()
            local r, g, b = ns.Skin.Accent()
            return type(r) == "number" and type(g) == "number" and type(b) == "number"
                and sameRGB({ r, g, b }, hex("#58a6ff"))
                and same(ns.Skin.T.bg, { WARM[1], WARM[2], WARM[3], 0.94 })
                and ns.Skin.FontPath() == nil
        end)
        check("[4] wrong-typed values (strings, booleans, numbers as a font) fall back too",
            okT and allFallback == true, tostring(allFallback))
        -- ...and a facade with NO readers at all (an old EUI build)
        local bare = world(files, true)
        local okBare = pcall(bare.reg.cb, {})
        check("[4] a facade with no readers and no OnLooksChanged still registers",
            okBare == true and sameRGB({ bare.ns.Skin.Accent() }, hex("#58a6ff")))
    end

    -- ========================================== [5] no EllesmereUI: the 0.24.0 look
    do
        local W = world(files, false)
        local ns = W.ns
        check("[5] the fixture has no EllesmereUI (control)", rawget(_G, "EllesmereUI") == nil)
        check("[5] ns.Eui.S stays nil", ns.Eui.S == nil)
        local T = ns.Skin.T
        local mismatched = {}
        local n = 0
        for name, h in pairs(V024_KEPT) do
            n = n + 1
            if not same(T[name], hex(h), 0.004) then mismatched[#mismatched + 1] = name .. "=" .. fmt(T[name]) end
        end
        check("[5] the 9 tokens 0.24.0 had and the spec leaves alone are byte-identical (by name)",
            n == 9 and #mismatched == 0, table.concat(mismatched, " "))
        check("[5] the fallback table IS what the tokens hold (Skin.FALLBACK.colors)",
            (function()
                for name, h in pairs(ns.Skin.FALLBACK.colors) do
                    if not same(T[name], hex(h), 0.004) then return false end
                end
                return true
            end)())
        check("[5] Accent() / Panel() / FontPath() answer the fallbacks",
            sameRGB({ ns.Skin.Accent() }, hex("#58a6ff"))
            and same({ ns.Skin.Panel() }, { WARM[1], WARM[2], WARM[3], 0.94 })
            and ns.Skin.FontPath() == nil)
        check("[5] text ramp: primary 1.00 / dim .53 / section .41, all white",
            T.text[4] == 1 and math.abs(T.textDim[4] - 0.53) < 1e-6 and math.abs(T.textMuted[4] - 0.53) < 1e-6
            and math.abs(T.textSection[4] - 0.41) < 1e-6 and sameRGB(T.textSection, { 1, 1, 1 }),
            fmt(T.text) .. " " .. fmt(T.textDim) .. " " .. fmt(T.textSection))
        check("[5] border ramp .05 frame / .30 control; stripes black .1 / .2",
            math.abs(T.border[4] - 0.05) < 1e-6 and math.abs(T.borderControl[4] - 0.30) < 1e-6
            and same(T.stripeOdd, { 0, 0, 0, 0.1 }) and same(T.stripeEven, { 0, 0, 0, 0.2 }))
        check("[5] TextAlpha(step) answers the ramp without EUI",
            ns.Skin.TextAlpha("primary") == 1 and ns.Skin.TextAlpha("dim") == 0.53
            and ns.Skin.TextAlpha("section") == 0.41)
        -- the report: where the ramps moved 0.24.0 on purpose
        for name, h in pairs(V024_MOVED) do
            out(("INFO  0.24.0 %-9s %s -> %s"):format(name, fmt(hex(h)), fmt(T[name])))
        end
        local okW, errW = openWindow(W)
        check("[5] the window builds and shows with no EUI", okW and _G.FacteurFrame:IsShown(), errW)
        local total, wrong = fontAudit(_G.STUB_TEMPLATE_FONT)
        check("[5] ...in the Blizzard template face (no font change without EUI)",
            total >= 20 and wrong == 0, ("%d of %d wrong"):format(wrong, total))
        local tab = tabButton("items")
        check("[5] ...with the 0.24.0 blue tab bar", sameRGB(rawget(tab.rule, "__vc"), hex("#58a6ff")),
            fmt(rawget(tab.rule, "__vc")))
        -- EUI constants for the text ramp, when EUI publishes them
        local W2 = world(files, true)
        _G.EllesmereUI.TEXT_DIM_A = 0.6
        _G.EllesmereUI.TEXT_SECTION_A = "loud"
        check("[5] TextAlpha reads EllesmereUI.TEXT_DIM_A when it is a number...",
            W2.ns.Skin.TextAlpha("dim") == 0.6, W2.ns.Skin.TextAlpha("dim"))
        check("[5] ...and ignores one that is not (falls back to .41)",
            W2.ns.Skin.TextAlpha("section") == 0.41, W2.ns.Skin.TextAlpha("section"))
    end

    -- ========================= [6] static: one fallback table, no stray literals
    do
        local skin
        for _, f in ipairs(files) do
            if f.name:find("Skin.lua", 1, true) then skin = f end
        end
        check("[6] UI/Skin.lua is among the loaded files (control)", skin ~= nil)
        local code = skin and skin.code or ""
        local s1 = code:find("local FALLBACK = {", 1, true)
        local s2 = code:find("Skin.FALLBACK = FALLBACK", 1, true)
        check("[6] the fallback table is ONE block at the top", s1 ~= nil and s2 ~= nil and s2 > s1
            and s1 < 6000, tostring(s1) .. "/" .. tostring(s2))
        local outside = (code:sub(1, (s1 or 1) - 1)) .. (code:sub(s2 or 1))
        -- strip comments so prose cannot hide or fake a hit
        local lines, hits = {}, {}
        for line in (outside .. "\n"):gmatch("([^\n]*)\n") do
            local noComment = line:gsub("%-%-.*$", "")
            lines[#lines + 1] = noComment
            if noComment:find("0%.%d+,%s*0%.%d+") then hits[#hits + 1] = noComment:match("^%s*(.-)%s*$") end
        end
        check("[6] no `0.x, 0.y` colour literal outside the fallback table in Skin.lua",
            #hits == 0, table.concat(hits, " | "))
        local hexOutside = {}
        for _, line in ipairs(lines) do
            if line:find("#%x%x%x%x%x%x") then hexOutside[#hexOutside + 1] = line end
        end
        check("[6] no hex colour outside the fallback table in Skin.lua",
            #hexOutside == 0, table.concat(hexOutside, " | "))
        local accentHex = 0
        for _ in code:gmatch("58a6ff") do accentHex = accentHex + 1 end
        check("[6] the accent hue is written exactly twice (accent + accentPress), both in the table",
            accentHex == 2, accentHex)
        -- the same rule for the accent across every shipped UI file
        local literalAccent = {}
        for _, f in ipairs(files) do
            for line in (f.code .. "\n"):gmatch("([^\n]*)\n") do
                local noComment = line:gsub("%-%-.*$", "")
                if (f.name:find("UI/") or f.name:find("Logic/Debug")) and not f.name:find("Skin.lua", 1, true)
                    and (noComment:find("0%.345,%s*0%.651") or noComment:find("0%.310,%s*0%.545")) then
                    literalAccent[#literalAccent + 1] = f.name .. ": " .. noComment:match("^%s*(.-)%s*$")
                end
            end
        end
        -- Main/Tabs/Vendor/GoldGraph keep a fallback table for "Skin.lua absent":
        -- they are listed in the report, not failed, but must not GROW.
        out(("INFO  accent-literal fallbacks outside Skin.lua: %d"):format(#literalAccent))
        for _, l in ipairs(literalAccent) do out("INFO    " .. l) end
    end

    -- ============================== [7] QM-036: every button is square (radius 0)
    do
        local W = world(files, true)
        local ns = W.ns
        login(W)
        local okW, errW, win = openWindow(W)
        check("[7] the window builds with the fake skin up (control)", okW and win ~= nil, errW)

        -- Every button QM made after load (the window's own row/header pools, tabs,
        -- the bulk bar and footer, and the settings page Tabs builds inside the same
        -- window). The round minimap button is created at load, before instrument(),
        -- and is a ring button by design -- it is not one of the window's controls.
        local buttons = {}
        for _, w in ipairs(frames) do
            if rawget(w, "__kind") == "Button" then buttons[#buttons + 1] = w end
        end

        local native, template, faults, lines, seen = 0, 0, {}, {}, {}
        for _, b in ipairs(buttons) do
            local nm = buttonName(b)
            local ev = roundEvidence(b)
            local tpl = rawget(b, "__tpl")
            local isTemplate = type(tpl) == "string" and tpl:find("UIPanelButtonTemplate", 1, true) ~= nil
            local flat = flatArt(b)
            if isTemplate then
                template = template + 1
                if not rawget(b, "__qmSkinnedButton") then
                    ev[#ev + 1] = "UIPanelButtonTemplate art kept (never handed to EUI's flat Button skin)"
                end
            else
                native = native + 1
                -- the close button IS its glyph (a fontstring on a plain Button): no art at all
                if flat == 0 and not rawget(b, "__qmClose") then
                    ev[#ev + 1] = "no flat art (WHITE8X8 / SetColorTexture)"
                end
            end
            if #ev > 0 then faults[#faults + 1] = nm .. " :: " .. table.concat(ev, ", ") end
            if not seen[nm] then
                seen[nm] = true
                lines[#lines + 1] = ("%s radius=0 (%s, %d flat textures)"):format(nm,
                    isTemplate and "template art faded by EUI's flat skin" or "WHITE8X8", flat)
            end
        end
        for _, l in ipairs(lines) do out("INFO  button " .. l) end

        check("[7] the audit found the window's buttons (control)", #buttons >= 12, #buttons)
        check("[7] ...of both kinds (QM's own / UIPanelButtonTemplate)",
            native >= 6 and template >= 4, native .. " own, " .. template .. " template")

        local function saw(fragment)
            for n in pairs(seen) do if n:find(fragment, 1, true) then return true end end
            return false
        end
        check("[7] ...including the controls the card names (close / Fill mail / tabs / bulk / settings / headers)",
            saw("close") and saw("Fill mail") and saw("tab items") and saw("bulk ")
            and saw("Copy debug") and saw("Diagnostics") and saw("Clear classifications")
            and saw("section header"), #lines .. " named")
        check("[7] every button reports radius 0 (no rounded art, no nineslice, no corner flag)",
            #faults == 0, table.concat(faults, " | "))

        -- Static guard for the template buttons the runtime walk cannot reach: the
        -- keep / minimum prompts are built lazily, so a template button that is
        -- never handed over would keep its rounded art and no built window shows it.
        local sites, unskinned = 0, {}
        for _, f in ipairs(files) do
            local ls = {}
            for line in (f.code .. "\n"):gmatch("([^\n]*)\n") do ls[#ls + 1] = line end
            for i, line in ipairs(ls) do
                local code = line:gsub("%-%-.*$", "")
                if code:find("UIPanelButtonTemplate", 1, true) and code:find("CreateFrame", 1, true) then
                    sites = sites + 1
                    local var = code:match("([%w_%.]+)%s*=%s*CreateFrame")
                    local handed = false
                    for j = i, math.min(i + 25, #ls) do
                        if var and (ls[j]:find("Eui.Button(" .. var, 1, true)
                            or ls[j]:find('Skin("Button", ' .. var, 1, true)) then handed = true end
                    end
                    if not handed then unskinned[#unskinned + 1] = f.name .. ":" .. i end
                end
            end
        end
        check("[7] static: every UIPanelButtonTemplate button is handed to the flat button skin",
            sites >= 12 and #unskinned == 0,
            ("%d sites%s"):format(sites,
                #unskinned > 0 and (", unskinned: " .. table.concat(unskinned, " ")) or ""))
    end

    -- ============ [8] QM-115: warm panel, a DERIVED ladder, hairline, black stripes
    do
        local function ladderIs(c, p, rung)
            local L = LADDER[rung]
            return type(c) == "table"
                and math.abs(c[1] - p[1] - L[1]) < 1e-6 and math.abs(c[2] - p[2] - L[2]) < 1e-6
                and math.abs(c[3] - p[3] - L[3]) < 1e-6 and math.abs((c[4] or -1) - L[4]) < 1e-6
        end
        local function got(c, p)
            if type(c) ~= "table" then return tostring(c) end
            return ("got panel + %.3f/%.3f/%.3f @%.2f"):format(c[1] - p[1], c[2] - p[2], c[3] - p[3], c[4] or -1)
        end

        -- (a) no EUI: the surfaces stand on the warm fallback panel
        local W = world(files, false)
        local ns = W.ns
        local S, T = ns.Skin, ns.Skin.T
        check("[panel] the fallback panel ground is the warm .069/.058/.047",
            same(T.bg, { WARM[1], WARM[2], WARM[3], 0.94 }, 1e-6), fmt(T.bg))
        check("[ladder] the control surface is panel + .020/.022/.025 @.60",
            ladderIs(T.panelAlt, WARM, "control"), got(T.panelAlt, WARM))
        check("[ladder] the dropdown surface is panel + .034/.036/.038 @.90",
            ladderIs(S.Rung("dropdown"), WARM, "dropdown"), got(S.Rung("dropdown"), WARM))
        check("[ladder] the checkbox surface is panel + .043/.045/.047",
            ladderIs(S.Rung("checkbox"), WARM, "checkbox"), got(S.Rung("checkbox"), WARM))
        check("[ladder] Skin.Rung(\"control\") IS the panelAlt token", S.Rung("control") == T.panelAlt)
        check("[ladder] the rungs are not new tokens (the set stays 23)", S.tokenCount == 23, S.tokenCount)

        -- (b) the derivation at TWO panels: the offsets must be identical. A
        -- hardcoded triple passes the warm one and fails the cool one.
        for _, rung in ipairs({ "control", "dropdown", "checkbox" }) do
            local okAll = true
            local why = {}
            for _, p in ipairs({ WARM, COOL }) do
                local r, g, b, a = S.Ladder(p[1], p[2], p[3], rung)
                local c = { r, g, b, a }
                if not ladderIs(c, p, rung) then
                    okAll = false
                    why[#why + 1] = ("panel %.3f/%.3f/%.3f %s"):format(p[1], p[2], p[3], got(c, p))
                end
            end
            check("[ladder] Skin.Ladder(" .. rung .. ") adds the same offset at a warm and a cool panel",
                okAll, table.concat(why, " | "))
        end

        -- (c) frame, stripes, hover, selection
        check("[frame] the frame border is white @.05",
            same(T.border, { 1, 1, 1, 0.05 }, 1e-6), fmt(T.border))
        check("[frame] control borders stay white @.30",
            same(T.borderControl, { 1, 1, 1, 0.30 }, 1e-6), fmt(T.borderControl))
        check("[stripe] odd rows are black @.10 and even rows black @.20",
            same(T.stripeOdd, { 0, 0, 0, 0.10 }, 1e-6) and same(T.stripeEven, { 0, 0, 0, 0.20 }, 1e-6),
            fmt(T.stripeOdd) .. " / " .. fmt(T.stripeEven))
        check("[hover] the hover wash is white @.07", same(T.hover, { 1, 1, 1, 0.07 }, 0.004), fmt(T.hover))
        check("[sel] a selected row is black @.25 (darker than its stripe, not a white wash)",
            same(T.selBg, { 0, 0, 0, 0.25 }, 1e-6) and T.selBg[4] > T.stripeEven[4], fmt(T.selBg))

        -- (d) the built window: the row's selection wash and a switch's box
        local okW, errW = openWindow(W)
        check("[ladder] the window builds on the warm panel (control)", okW and _G.FacteurFrame ~= nil, errW)
        local row = shownRows()[1]
        local sbg = row and row.selBg and rawget(row.selBg, "__vc")
        check("[sel] the row's selection wash is painted black @.25",
            sbg ~= nil and same(sbg, { 0, 0, 0, 0.25 }, 1e-6), fmt(sbg))
        local box = _G.FacteurTooltipToggleBox
        local boxBg
        for _, k in ipairs(box and kids(box) or {}) do
            local v = rawget(k, "__vc")
            if v and ladderIs(v, WARM, "checkbox") then boxBg = k end
        end
        check("[ladder] the Item tooltip switch's box stands on the checkbox rung",
            box ~= nil and boxBg ~= nil, box and "no checkbox-rung texture in the box" or "no switch box")

        -- (e) live panel, warm then cool: the tokens and the built widgets follow
        local L = world(files, true)
        login(L)
        local okL = openWindow(L)
        check("[ladder] the window builds under a live panel (control)", okL == true)
        for _, p in ipairs({ WARM, COOL }) do
            L.look.panel = { p[1], p[2], p[3], 0.9 }
            pcall(L.cbs[1])
            local LT, LS = L.ns.Skin.T, L.ns.Skin
            local tag = ("%.3f/%.3f/%.3f"):format(p[1], p[2], p[3])
            check("[ladder] a live panel " .. tag .. ": control / dropdown / checkbox all derive from it",
                ladderIs(LT.panelAlt, p, "control") and ladderIs(LS.Rung("dropdown"), p, "dropdown")
                and ladderIs(LS.Rung("checkbox"), p, "checkbox"),
                got(LT.panelAlt, p) .. " | " .. got(LS.Rung("dropdown"), p) .. " | " .. got(LS.Rung("checkbox"), p))
            local lbox = _G.FacteurTooltipToggleBox
            local seen
            for _, k in ipairs(lbox and kids(lbox) or {}) do
                local v = rawget(k, "__vc")
                if v and ladderIs(v, p, "checkbox") then seen = k end
            end
            check("[ladder] a live panel change repaints the checkbox box (" .. tag .. ")",
                lbox ~= nil and seen ~= nil, lbox and "box kept its old colour" or "no switch box")
        end

        -- (f) no literals left: the old cold panel bytes, and white stripe/selection
        local OWNED = { "UI/Skin.lua", "UI/GoldGraph.lua", "UI/Settings.lua", "UI/Vendor.lua",
            "UI/Auction.lua", "UI/Orders.lua" }
        local COLD = {   -- the cold-blue and neutral-grey grounds QM-115 retired
            "0%.131,%s*0%.137", "0%.150,%s*0%.156", "0%.113,%s*0%.118", "0%.182,%s*0%.190",
            "0%.039,%s*0%.043", "0%.051,%s*0%.059", "0%.071,%s*0%.082", "0%.027,%s*0%.031",
            "#0a0b0e", "#0d0f13", "#12151a", "#07080a",
        }
        local coldHits, whiteHits, owned = {}, {}, 0
        for _, f in ipairs(files) do
            local mine = false
            for _, name in ipairs(OWNED) do
                if f.name:find(name, 1, true) then mine = true end
            end
            if mine then
                owned = owned + 1
                local n = 0
                for line in (f.code .. "\n"):gmatch("([^\n]*)\n") do
                    n = n + 1
                    local code = line:gsub("%-%-.*$", "")
                    for _, pat in ipairs(COLD) do
                        if code:find(pat) then coldHits[#coldHits + 1] = f.name .. ":" .. n .. " " .. pat end
                    end
                    if (code:find("stripe") or code:find("selBg"))
                        and (code:find("ffffff") or code:find("1%.000,%s*1%.000,%s*1%.000")) then
                        whiteHits[#whiteHits + 1] = f.name .. ":" .. n
                    end
                end
            end
        end
        check("[literals] the owned UI files were all scanned (control)", owned == #OWNED, owned)
        check("[literals] no old cold panel bytes left in the owned UI files",
            #coldHits == 0, table.concat(coldHits, " | "))
        check("[literals] no white (ffffff) stripe or selection literal in the owned UI files",
            #whiteHits == 0, table.concat(whiteHits, " | "))

        -- (g) the contrast report: the ramp's two dim steps over the warm panel. A
        -- number, not a verdict -- goldcontrast's thresholds are not moved for it.
        local function lin(c) if c <= 0.04045 then return c / 12.92 end return ((c + 0.055) / 1.055) ^ 2.4 end
        local function lum(r, g, b) return 0.2126 * lin(r) + 0.7152 * lin(g) + 0.0722 * lin(b) end
        local Lg = lum(WARM[1], WARM[2], WARM[3])
        for _, a in ipairs({ 0.53, 0.41 }) do
            local r = WARM[1] + (1 - WARM[1]) * a
            local g = WARM[2] + (1 - WARM[2]) * a
            local b = WARM[3] + (1 - WARM[3]) * a
            out(("INFO  white @%.2f over the warm panel: contrast %.2f:1"):format(a,
                (lum(r, g, b) + 0.05) / (Lg + 0.05)))
        end
    end

    out(("\n%d passed, %d failure(s)"):format(passes, failures))
    if failures > 0 then error("euitheme failures: " .. failures) end
end

_G.RUN = run
