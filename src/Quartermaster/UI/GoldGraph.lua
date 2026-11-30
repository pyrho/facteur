-- UI/GoldGraph.lua
-- QM-026: the account's total gold over time, as a bar graph. QM-032: it is the
-- GOLD tab of the one /qm window now -- GoldGraph.BuildPage(parent) is called by
-- UI/Tabs.lua and builds into the window; there is no frame of its own, no close
-- button and no Escape handling (the window owns all three).
--
--   /qm gold graph      open the window on the GOLD tab / close it from there
--   Graph button        on the settings page, in the Gold column: switches the tab
--
-- The numbers come from Logic/Gold.lua (Gold.History / Gold.Bucket): this file
-- only draws them. One bar per bucket, every bar a flat WHITE8X8 rectangle --
-- Forever 16001 has no SetGradientAlpha, and a rotated line would only be
-- needed for a slanted stroke, which a bar chart does not have, so there is no
-- SetRotation anywhere in here.
--
-- Same shape as UI/Vendor.lua and UI/DebugMenu.lua: its own event frame and NO
-- hunk in UI/Main.lua (so no upvalue risk there). It redraws when the tab is
-- revealed (Tabs.Select calls GoldGraph.Draw) and on a range click; there is no
-- OnUpdate loop.
--
-- The axis is NOT zero-based: the lowest bar on screen is the minimum and the
-- tallest the maximum (labelled at the left), because an account that moves
-- 3% in a week is invisible on a zero-based chart. A flat series (min == max)
-- draws every bar at half height instead of dividing by zero.
--
-- CreateFrame is a global, not a frame method.

local _, ns = ...

local GoldGraph = {}
ns.GoldGraph = GoldGraph

local WHITE8X8 = "Interface\\Buttons\\WHITE8X8"

-- Colour tokens: the live skin, with a literal set as the fallback so a missing
-- token never aborts Build (0.19.5 lost a whole window to one nil colour).
local C = {
    bg          = { 0.039, 0.043, 0.055, 0.94 },
    panel       = { 0.051, 0.059, 0.075, 1.00 },
    panelAlt    = { 0.071, 0.082, 0.102, 1.00 },
    footer      = { 0.027, 0.031, 0.039, 1.00 },
    text        = { 0.957, 0.961, 0.969, 1.00 },
    textDim     = { 0.761, 0.773, 0.800, 1.00 },
    textMuted   = { 0.569, 0.584, 0.620, 1.00 },
    border      = { 1.000, 1.000, 1.000, 0.18 },
    divider     = { 1.000, 1.000, 1.000, 0.08 },
    hover       = { 1.000, 1.000, 1.000, 0.07 },
    accent      = { 0.345, 0.651, 1.000, 0.90 },
    accentRule  = { 0.345, 0.651, 1.000, 0.55 },
    accentPress = { 0.345, 0.651, 1.000, 0.18 },
}
if ns.Skin and type(ns.Skin.T) == "table" then
    for k, v in pairs(ns.Skin.T) do C[k] = v end
end

local W, H = 618, 497                 -- QM-032: the page under the title band + tab bar
local HEAD_H, FOOT_H = 30, 24
local PAD = 10
local CHIP_W, CHIP_H, CHIP_GAP = 38, 18, 4
local PLOT_L, PLOT_R = 70, 12        -- room for the min / max labels on the left
local PLOT_TOP = 62                  -- from the window top
local PLOT_BOTTOM = FOOT_H + 8       -- from the window bottom
local PLOT_W = W - PLOT_L - PLOT_R   -- 338
local PLOT_H = H - PLOT_TOP - PLOT_BOTTOM
local MIN_BAR_H = 2                  -- the lowest bar is still a visible sliver
local SLOT_MIN, SLOT_MAX = 6, 16     -- px per bar slot (bar + 1px gap)
local MAX_BARS = math.floor(PLOT_W / SLOT_MIN)

GoldGraph.MAX_BARS = MAX_BARS
GoldGraph.PLOT_H = PLOT_H
GoldGraph.EMPTY_TEXT = "Not enough history yet - one sample every 15 minutes."
GoldGraph.EMPTY_NOTE = "History starts now; nothing earlier can be backfilled."

-- Everything kept between calls lives in one table: chunk locals are upvalues
-- for every function in this file (Lua 5.1 allows 60 per function).
local S = {
    frame = nil, range = "7d", bars = {}, chips = {},
    model = nil, draws = 0,
}

-- --------------------------------------------------------------- pure parts

--- Bar heights (px) for `bars` ({ total = copper, ... }) in a plot `plotH` tall.
--- Lowest value -> minH, highest -> plotH, the rest in proportion, so heights
--- are monotonic in the values and never negative. A flat series (hi == lo)
--- gets half the plot for every bar. Returns heights, lo, hi.
function GoldGraph.Heights(bars, plotH, minH)
    local out = {}
    plotH = tonumber(plotH) or PLOT_H
    minH = tonumber(minH) or MIN_BAR_H
    if minH < 0 then minH = 0 end
    if minH > plotH then minH = plotH end
    local lo, hi
    for _, b in ipairs(bars or {}) do
        local v = tonumber(b.total) or 0
        if not lo or v < lo then lo = v end
        if not hi or v > hi then hi = v end
    end
    if not lo then return out, 0, 0 end
    local span = hi - lo
    for i, b in ipairs(bars) do
        local v = tonumber(b.total) or 0
        local h
        if span <= 0 then
            h = math.max(minH, math.floor(plotH / 2))
        else
            h = minH + (v - lo) / span * (plotH - minH)
        end
        if h < 0 then h = 0 end
        out[i] = h
    end
    return out, lo, hi
end

--- What a bar says when hovered: "2026-11-30 12:05 · 1,234g 56s · 3 characters".
--- Returns that line and (for a bar standing for several samples) a second one.
function GoldGraph.TipText(bar)
    if type(bar) ~= "table" then return "", nil end
    local chars = tonumber(bar.chars) or 0
    local line = ("%s · %s · %d %s"):format(
        ns.Gold.Stamp(bar.t), ns.Gold.Coin(bar.total), chars,
        chars == 1 and "character" or "characters")
    local merged = tonumber(bar.merged) or 1
    local more = merged > 1 and ("closing value of %d samples"):format(merged) or nil
    return line, more
end

--- The footer: "min X · max Y · avg Z · N samples".
function GoldGraph.FooterText(stats)
    stats = stats or {}
    local n = tonumber(stats.count) or 0
    local tail = ("%d sample%s"):format(n, n == 1 and "" or "s")
    if n < 2 then return tail end    -- one sample has no min/max/avg worth printing
    return ("min %s · max %s · avg %s · %s"):format(
        ns.Gold.Coin(stats.min), ns.Gold.Coin(stats.max), ns.Gold.Coin(stats.avg), tail)
end

--- Everything one draw needs, from the saved history and nothing else.
function GoldGraph.Model(range, now)
    local rows, stats = ns.Gold.History(range, now)
    local bars = ns.Gold.Bucket(rows, MAX_BARS)
    local heights, lo, hi = GoldGraph.Heights(bars, PLOT_H, MIN_BAR_H)
    return {
        range = range, rows = rows, stats = stats, bars = bars, heights = heights,
        lo = lo, hi = hi, empty = stats.count < 2,
    }
end

-- ----------------------------------------------------------------- drawing

local function Solid(parent, layer, sub, col, alpha)
    -- The 4th CreateTexture argument is a draw sublevel, hard-capped to [-8, 7]
    -- on Forever: past it the whole Build aborts silently. Clamp it here.
    local t = parent:CreateTexture(nil, layer or "BACKGROUND", nil,
        math.max(-8, math.min(7, sub or 0)))
    t:SetTexture(WHITE8X8)
    t:SetVertexColor(col[1], col[2], col[3], alpha or col[4] or 1)
    return t
end

--- A UI/Skin.lua drawing call, or nothing when the skin layer is absent: the
--- window still works, just plainer.
local function Skin(name, ...)
    local layer = ns.Skin
    if type(layer) == "table" and type(layer[name]) == "function" then
        return layer[name](...)
    end
end

local function Tint(fs, col)
    fs:SetTextColor(col[1], col[2], col[3])
end

local function InCombat()
    local fn = rawget(_G, "InCombatLockdown")
    if type(fn) ~= "function" then return false end
    local ok, v = pcall(fn)
    return ok and v and true or false
end

--- The hit frame + texture for bar slot `i` (made once, reused).
local function BarAt(i)
    local b = S.bars[i]
    if b then return b end
    local hit = CreateFrame("Frame", nil, S.plot)
    hit:EnableMouse(true)
    local tex = Solid(hit, "ARTWORK", 0, C.accent)
    hit:SetScript("OnEnter", function(self)
        if self.__bar then tex:SetVertexColor(C.text[1], C.text[2], C.text[3], 0.95) end
        local line, more = GoldGraph.TipText(self.__bar)
        if line == "" then return end
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:AddLine(line, 1, 1, 1)
        if more then GameTooltip:AddLine(more, 0.6, 0.6, 0.65) end
        GameTooltip:Show()
    end)
    hit:SetScript("OnLeave", function(self)
        local a = self.__alpha or 0.7
        tex:SetVertexColor(C.accent[1], C.accent[2], C.accent[3], a)
        GameTooltip:Hide()
    end)
    b = { hit = hit, tex = tex }
    S.bars[i] = b
    return b
end

--- Lay `model` out on the plot. Never throws on an empty model.
local function Paint(model)
    local f = S.frame
    if not f then return end
    local bars = model.bars
    local n = #bars
    S.draws = S.draws + 1
    S.model = model

    local total = ns.Gold.Total()
    S.current:SetText(ns.Gold.Coin(total))
    S.footer:SetText(GoldGraph.FooterText(model.stats))

    for _, key in ipairs(ns.Gold.RANGE_ORDER) do
        local chip = S.chips[key]
        if chip then
            Skin("ChipActive", chip, key == model.range)
            Tint(chip.label, key == model.range and C.text or C.textMuted)
        end
    end

    if model.empty then
        S.emptyFS:SetText(GoldGraph.EMPTY_TEXT .. "\n" .. GoldGraph.EMPTY_NOTE)
        S.emptyFS:Show()
        S.maxFS:SetText("")
        S.minFS:SetText("")
        for _, b in pairs(S.bars) do b.hit:Hide() end
        return
    end
    S.emptyFS:Hide()
    S.maxFS:SetText(ns.Gold.Coin(model.hi, true))
    S.minFS:SetText(ns.Gold.Coin(model.lo, true))

    local slot = math.max(SLOT_MIN, math.min(SLOT_MAX, math.floor(PLOT_W / n)))
    for i = 1, n do
        local b = BarAt(i)
        local hit = b.hit
        hit.__bar = bars[i]
        hit:ClearAllPoints()
        hit:SetPoint("BOTTOMLEFT", S.plot, "BOTTOMLEFT", (i - 1) * slot, 0)
        hit:SetSize(slot, PLOT_H)
        local h = model.heights[i] or 0
        b.tex:ClearAllPoints()
        b.tex:SetPoint("BOTTOMLEFT", hit, "BOTTOMLEFT", 0, 0)
        b.tex:SetSize(math.max(1, slot - 1), math.max(0, h))
        -- the newest bar is the live one: full strength
        hit.__alpha = (i == n) and 0.95 or 0.65
        b.tex:SetVertexColor(C.accent[1], C.accent[2], C.accent[3], hit.__alpha)
        hit:Show()
    end
    for i = n + 1, #S.bars do S.bars[i].hit:Hide() end
end

function GoldGraph.Draw()
    return Paint(GoldGraph.Model(S.range))
end

function GoldGraph.SetRange(range)
    if ns.Gold.RANGES[range] == nil then return false end
    S.range = range
    if S.frame and S.frame:IsShown() then GoldGraph.Draw() end
    return true
end

local function MakeChip(parent, key, x)
    local chip = CreateFrame("Button", nil, parent)
    chip:SetSize(CHIP_W, CHIP_H)
    chip:SetPoint("TOPRIGHT", parent, "TOPRIGHT", x, -(HEAD_H + 6))
    local bg = Solid(chip, "BACKGROUND", -2, C.panelAlt)
    bg:SetAllPoints(chip)
    Skin("Border", chip, C.border)
    chip.label = chip:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    chip.label:SetPoint("CENTER", chip, "CENTER", 0, 0)
    chip.label:SetText(key)
    Skin("ChipPress", chip)
    chip:SetScript("OnClick", function() GoldGraph.SetRange(key) end)
    S.chips[key] = chip
    return chip
end

--- Build the GOLD page into `parent` (the /qm window) and return it. Called once
--- by Tabs.Install. An opaque, mouse-enabled frame: it hides the bag list under it
--- and eats the clicks aimed at it. No drag handlers, no close button.
function GoldGraph.BuildPage(parent, _, _, pageLevel)
    if S.frame then return S.frame end
    local f = CreateFrame("Frame", "QuartermasterGoldGraph", parent)
    if pageLevel then f:SetFrameLevel(pageLevel) end   -- before the children exist
    S.frame = f
    f:SetSize(W, H)
    f:SetPoint("TOPLEFT", parent, "TOPLEFT", 1, -62)
    f:EnableMouse(true)

    -- the ground is opaque on purpose (see Tabs.lua); the window's own band and
    -- outline already frame the page
    local ground = Solid(f, "BACKGROUND", -7, C.bg, 1)
    ground:SetAllPoints(f)
    local rule = Solid(f, "BORDER", 1, C.divider)
    rule:SetPoint("TOPLEFT", f, "TOPLEFT", 0, -HEAD_H)
    rule:SetPoint("TOPRIGHT", f, "TOPRIGHT", 0, -HEAD_H)
    rule:SetHeight(1)
    Skin("FooterBar", f, FOOT_H)

    local title = f:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    title:SetPoint("TOPLEFT", f, "TOPLEFT", PAD, -9)
    title:SetText("GOLD")
    Tint(title, C.text)

    S.current = f:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    S.current:SetPoint("LEFT", title, "RIGHT", 12, 0)
    S.current:SetJustifyH("LEFT")
    S.current:SetTextColor(1.0, 0.82, 0.25)

    -- range chips, right-aligned under the header rule: 7d | 30d | all
    local order = ns.Gold.RANGE_ORDER
    for i = #order, 1, -1 do
        MakeChip(f, order[i], -(PAD + (#order - i) * (CHIP_W + CHIP_GAP)))
    end
    local caption = f:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    caption:SetPoint("TOPLEFT", f, "TOPLEFT", PAD, -(HEAD_H + 9))
    caption:SetText("account total")
    Tint(caption, C.textMuted)

    -- the plot: hairline baseline, labels at the left, bars on top
    S.plot = CreateFrame("Frame", nil, f)
    S.plot:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", PLOT_L, PLOT_BOTTOM)
    S.plot:SetSize(PLOT_W, PLOT_H)
    local base = Solid(S.plot, "BORDER", 0, C.divider)
    base:SetPoint("BOTTOMLEFT", S.plot, "BOTTOMLEFT", 0, -1)
    base:SetPoint("BOTTOMRIGHT", S.plot, "BOTTOMRIGHT", 0, -1)
    base:SetHeight(1)

    S.maxFS = f:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    S.maxFS:SetPoint("TOPRIGHT", S.plot, "TOPLEFT", -6, 0)
    S.maxFS:SetJustifyH("RIGHT")
    Tint(S.maxFS, C.textDim)
    S.minFS = f:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    S.minFS:SetPoint("BOTTOMRIGHT", S.plot, "BOTTOMLEFT", -6, 0)
    S.minFS:SetJustifyH("RIGHT")
    Tint(S.minFS, C.textDim)

    S.emptyFS = f:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    S.emptyFS:SetPoint("CENTER", S.plot, "CENTER", 0, 0)
    S.emptyFS:SetWidth(PLOT_W - 20)
    S.emptyFS:SetJustifyH("CENTER")
    S.emptyFS:SetWordWrap(true)
    Tint(S.emptyFS, C.textMuted)

    S.footer = f:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    S.footer:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", PAD, 7)
    S.footer:SetJustifyH("LEFT")
    S.footer:SetWordWrap(false)
    Tint(S.footer, C.textMuted)

    -- Redrawn by Tabs.Select when the tab is revealed and on a range click; there
    -- is no OnUpdate loop and no OnShow draw (one path, no double paint).
    f:SetScript("OnHide", function() GameTooltip:Hide() end)
    return f
end

--- Open the window on the GOLD tab. A build error is reported by Tabs, never
--- thrown at a click.
function GoldGraph.Open()
    local tabs = ns.Tabs
    if type(tabs) ~= "table" or type(tabs.Show) ~= "function" then
        S.lastError = "tabs module not loaded"
        ns.Print("gold graph failed to open: " .. S.lastError)
        return false
    end
    local ok = tabs.Show("gold")
    if not ok then
        S.lastError = S.lastError or "the GOLD page did not build"
        return false
    end
    return true
end

--- Leave the GOLD tab (back to ITEMS); the window itself stays up.
function GoldGraph.Close()
    local tabs = ns.Tabs
    if type(tabs) == "table" and tabs.Current and tabs.Current() == "gold" then
        tabs.Select("items")
    end
end

--- /qm gold graph: open the window on GOLD, or close the window when it is
--- already showing GOLD.
function GoldGraph.Toggle()
    local tabs = ns.Tabs
    if type(tabs) ~= "table" or type(tabs.Toggle) ~= "function" then
        return GoldGraph.Open()
    end
    return tabs.Toggle("gold")
end

--- Read-only state for /qm debug. Never builds, draws or samples.
function GoldGraph.Info()
    return {
        built = S.frame ~= nil, shown = S.frame ~= nil and S.frame:IsShown() or false,
        range = S.range, draws = S.draws, error = S.lastError,
        bars = S.model and #S.model.bars or 0,
    }
end

-- ------------------------------------------------------- sampling + events

--- One sample, with this character's purse written into the ledger first: the
--- ledger is only as fresh as the last Gold.Record, and Main's own PLAYER_MONEY
--- handler may run before OR after this one.
function GoldGraph.Take()
    if type(ns.Gold.Record) == "function" then pcall(ns.Gold.Record) end
    local ok, row, how = pcall(ns.Gold.Sample)
    if ok and row and S.frame and S.frame:IsShown() then pcall(GoldGraph.Draw) end
    return ok and row or nil, how
end

-- Its own event frame: sampling must run with the window never opened.
local boot = CreateFrame("Frame")
GoldGraph.boot = boot
boot:RegisterEvent("PLAYER_LOGIN")
boot:RegisterEvent("PLAYER_MONEY")
pcall(boot.RegisterEvent, boot, "PLAYER_REGEN_ENABLED")
boot:SetScript("OnEvent", function(_, event)
    if event == "PLAYER_REGEN_ENABLED" then
        -- a sample the fight refused is taken now, not lost
        if ns.Gold.pendingCombat and not InCombat() then GoldGraph.Take() end
        return
    end
    GoldGraph.Take()
end)

-- /qm gold graph. UI/Main.lua owns the /qm handler and is not touched: this
-- file loads after it and answers the one phrase it owns, passing the rest on.
local function HookSlash()
    local list = rawget(_G, "SlashCmdList")
    local orig = type(list) == "table" and list.QUARTERMASTER or nil
    if type(orig) ~= "function" or GoldGraph.hooked == orig then return false end
    local function handler(msg, ...)
        local m = tostring(msg or ""):lower()
        if m:match("^%s*gold%s+graph") then
            GoldGraph.Toggle()
            return
        end
        return orig(msg, ...)
    end
    list.QUARTERMASTER = handler
    GoldGraph.hooked = handler
    return true
end
GoldGraph.HookSlash = HookSlash
HookSlash()
