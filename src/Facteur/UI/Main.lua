-- UI/Main.lua
-- The Facteur window: scans the current toon's bags and lists one
-- verdict per item (icon, Keep / Mail to <toon> / AH / Vendor / Look, plus the
-- reason). "Fill mail" pre-fills the game's Send-Mail page for the items that
-- go to one toon. /fac opens it; /fac mail fills the first toon's mail at a
-- mailbox.
--
-- Rows are frames, not bare font strings: each has its own item icon, a
-- single-line name column and a right-aligned reason column, all with word
-- wrap OFF, so a long item can never push into the row below.
--
-- QM-008 (0.13.0): the list is grouped by DESTINATION (Keep, one Mail-to-<toon>
-- section per target, AH, Vendor, Look, plus a Muted section), every row ends in
-- a verdict chip (left-click = next verdict, shift = previous, right-click = the
-- old menu), and a summary bar + filter row sit above the list. View state
-- (collapsed sections, muted verdicts, the filter text) is session-only and
-- lives in this file, never in SavedVariables.
--
-- QM-009 (0.14.0): multi-select (stored by itemID), bulk bar above the footer
-- buttons, and drag-and-drop onto section headers / bulk buttons, all calling
-- ns.ApplyVerdict(itemIDs, verdict, to).
--
-- Note: CreateFrame is a global, never a frame method. Templates that use
-- $parent (UIPanelScrollFrameTemplate) require a named parent frame.

local _, ns = ...
local Judge, Scan, Alts, Mail = ns.Judge, ns.Scan, ns.Alts, ns.Mail

local Main = {}

-- Polestar Graphite flat palette (Blizzard WHITE8X8 only, no external TGAs).
-- QM-013: the live values come from UI/Skin.lua (Polestar Hairline tokens);
-- the literal below stays as the fallback if that file is ever absent.
local WHITE8X8 = "Interface\\Buttons\\WHITE8X8"
-- QM-059 + QM-064: the addon's own BADGE in the title band. QM-059 shipped the
-- 16 px white line-glyph (FacteurMark16-white) tinted with the accent; at the
-- player's uiScale 0.64 a 16-UI-unit draw is ~10 physical pixels of a thin
-- white-on-dark squiggle, and he asked for the logo he already had. QM-064
-- drew the badge instead -- yellow plate, dark F, its own palette -- at >= 16
-- PHYSICAL pixels (Skin.PhysPx), so it was legible at every UI scale. QM-119
-- DRAWS the mark rather than painting it: a plate tinted with the LIVE accent
-- plus a serif italic F. QM-229 retires BOTH of those: the player picked the
-- slab-F mark (white ink on transparent) and the badge is that art -- the 128px
-- master (Media/FacteurIcon128.tga) drawn at ~16 device px, never upscaled, so
-- the sampler always has more source pixels than the quad. UI/Minimap.lua owns
-- the path (ns.MarkIcon) for the badge AND the collapsed mark. Textures load by
-- path; the .toc lists no Media\ line (it only names loadable Lua).
local C = {
    bg        = { 0.131, 0.137, 0.146, 0.94 }, -- #212325 @ 0.94
    panel     = { 0.150, 0.156, 0.165, 0.98 }, -- #26282A @ 0.98
    panelAlt  = { 0.182, 0.190, 0.202, 1.00 }, -- #2E3034 @ 1.00
    footer    = { 0.113, 0.118, 0.125, 1.00 }, -- #1D1E20 @ 1.00
    text      = { 0.974, 0.974, 0.974, 1.00 }, -- #F8F8F8
    textDim   = { 0.793, 0.801, 0.813, 1.00 }, -- #CACCCF
    textMuted = { 0.635, 0.646, 0.663, 1.00 }, -- #A2A5A9
    border    = { 1.000, 1.000, 1.000, 0.10 }, -- 1px hairline
    hover     = { 1.000, 1.000, 1.000, 0.07 }, -- row / button hover wash
    catch     = { 1.000, 1.000, 1.000, 0.07 }, -- 1px inner top catch-light
    thumb     = { 1.000, 1.000, 1.000, 0.22 }, -- resting scrollbar thumb
    thumbHi   = { 1.000, 1.000, 1.000, 0.35 }, -- hovered scrollbar thumb
    accent    = { 0.310, 0.545, 0.741, 0.90 }, -- #4F8BBD selected 1px border
    -- The title-band rule: Skin.T carries it, but the fallback table must build the
    -- window on its own too (0.19.5: this key was missing and Build aborted on a
    -- nil colour when Skin.lua was absent).
    divider   = { 1.000, 1.000, 1.000, 0.08 }, -- rules between bands
    textSection = { 1.000, 1.000, 1.000, 0.41 }, -- section headers
    borderControl = { 1.000, 1.000, 1.000, 0.30 }, -- control outlines
    selBg     = { 1.000, 1.000, 1.000, 0.08 }, -- selected row lighter wash
}
if ns.Skin and ns.Skin.T then
    for k, v in pairs(ns.Skin.T) do C[k] = v end
end

-- QM-197: the window is RESIZABLE from one grip in the bottom-right corner.
-- These two numbers are the MINIMUM *and* the default size, stated in UI units
-- -- the same units SetSize/SetResizeBounds take -- so the floor is 620x560 at
-- every uiScale (a floor stated in device pixels would shrink to 396x358 at the
-- player's 0.64). Everything else is derived from the LIVE frame in Main.Relayout.
local WIN_W, WIN_H = 620, 560
local HEAD_H = 38
-- QM-064: the header badge is stated in PHYSICAL pixels (16), never as a 16
-- UI-unit draw -- at uiScale 0.64 the latter is 10 device px of nothing. Main
-- converts it to the UI units SetSize wants through Main.PhysPx.
local MARK_PHYS = 16
-- QM-075: the badge needs a SURFACE of its own. On the window's own ARTWORK
-- layer it was under anything a later child painted -- EUI's shell installs
-- child frames at `parent:GetFrameLevel() + 1` and re-sketches on every show,
-- while the title survives only because a FontString is OVERLAY. So the mark
-- gets a host frame six levels up and paints on OVERLAY, sublevel 7.
local MARK_HOST_LEVEL = 6
local MARK_SUBLEVEL = 7
-- QM-211: the floating collapse mark. Stated in PHYSICAL pixels like the badge
-- -- the shipped art is 32x32, so 32 draws it 1:1 at any uiScale (at the
-- player's 0.64 that is 50 UI units, 32 device px on screen).
local COLLAPSE_PHYS = 32
-- QM-211: its frame level above the window's own. The window is DIALOG and the
-- mark has to outrank everything the window builds (pages sit at +pageLevel);
-- it never coexists with the TOOLTIP drag ghost because the window -- and so
-- the ghost -- is only up while the mark is hidden.
local COLLAPSE_LEVEL = 12
local SUM_H = 26                    -- summary bar under the title (QM-017: room)
local FILTER_H = 32                 -- filter row above the list
local BULK_H = 34                   -- bulk action bar above the footer
local FOOT_H = 56
local ROW_H = 30                    -- QM-017: the name line plus its subtext
local HEAD_ROW_H = 28               -- section header rows
local GUTTER = 28                   -- QM-197: the scroll's own insets: 8 left + 20 right
local REASON_W = 200
local CHIP_W, CHIP_H = 44, 18
-- QM-095: the name column's width, derived from the row's own columns so the box
-- the text is fitted to and the box the anchors draw are ONE number. The row
-- puts the icon at LEFT 9 and 16 wide and the label at icon.RIGHT + 8, so the
-- label starts at 9 + 16 + 8 = 33; then 8 (gap) - 200 (reason) - 8 (gap) - 44
-- (chip) - 10 (the chip's right inset): 592 - 33 - 8 - 200 - 8 - 44 - 10 = 289.
--
-- QM-197: ONE derivation, filled by Main.Relayout from the LIVE frame. `L` is
-- the only place a layout number exists: every row, header, label and page reads
-- it, and no path may re-derive 620 / 592 / 289 (the constants that stay are the
-- MINIMUM size, REASON_W and CHIP_W -- the reason column keeps its width and the
-- name column absorbs the slack). The load-time values are the default window's,
-- so a build that never resizes draws exactly what 0.29.32 drew.
local L = { w = WIN_W, h = WIN_H, content = WIN_W - GUTTER, label = 0 }
L.label = L.content - 33 - 8 - REASON_W - 8 - CHIP_W - 10
-- QM-017 margin pass (Polestar Hairline's "room round it"): lists are spaced,
-- not packed. Between two rows, between a header's accent rule and its first
-- row, and between one section's last row and the next header.
local ROW_GAP = 2
local HEAD_GAP = 4
local SECTION_GAP = 8
local LIST_TOP = HEAD_H + SUM_H + FILTER_H + 4 + ns.Tabs.H   -- QM-032: the tab bar sits under the title band
-- QM-018: how often the cursor poll asks what is on the cursor (16001 has no
-- cursor event), in seconds.
local DROP_POLL = 0.1

local frame, scroll, content, titleFS, mailButton
local summaryFS, filterBox, filterHint, emptyFS, hintFS
local bulkBar, bulkLabel, bulkMailBtn, bulkMailMenu
local ghost, dragWatcher, cursorWatch
local rowPool, headerPool, filterChips = {}, {}, {}
local bulkMailRows, bulkButtons = {}, {}
local menu, OpenMenu, HideMenu, Refresh, Render, OpenKeepPrompt
local SyncSelectionUI, UpdateBulkBar, HideBulkMailMenu
local CancelDrag, BeginDrag, FinishDrag, ClickRow, SelectSection, SelectAllVisible
local menuRows = {}
local COLOR = {
    keep    = "ff4dd44d",
    mail    = "ffffd200",
    auction = "ff6bd999",
    -- QM-093: enchanting violet (hue 270). Picked for distance, not taste: the
    -- nearest of the five tags is vendor at 123 RGB units, keep/mail/auction sit
    -- at 240/301/183. The two greys are 41 apart from each other, so a chip a
    -- player must tell from both needs a hue, not another grey.
    disenchant = "ffa64dff",
    -- QM-183: EQUIP is azure (hue 210) -- the one hue the six existing tags do
    -- not use. Its nearest neighbour is auction at 123 RGB units, the same
    -- distance the DE violet was picked at: far enough to read as its own chip.
    equip   = "ff4d9dff",
    -- QM-189: BANK is coral red -- the one hue with room left. Its nearest of the
    -- seven is look at 122 RGB units (mail 156, keep 190, vendor 138); every
    -- copper/brown candidate measured 93-116 from mail or the two greys, so the
    -- warm "vault" hue could not be told from them.
    bank    = "ffe05050",
    vendor  = "ffa2a5a9",
    look    = "ff7a7d82",
}
-- QM-256: a chip names a ROUTE -- where the item goes -- not the judge rule that
-- produced it. keep and look both mean "nothing happens here", so both read
-- STAY; mail and auction are the same letter to the bank alt, so both read BANK
-- (the row's reason still says which why: surplus above your floor, worth
-- selling, another toon is short, you cannot wear it); the bank alt's own
-- staging pile is VAULT. The VERDICTS are untouched -- rows, counts, the AH
-- panel, Fill, /fac debug and Judge.DeliveryTo still read the old names.
local TAG = {
    keep    = "STAY",
    look    = "STAY",
    mail    = "BANK",
    auction = "BANK",
    bank    = "VAULT",
    disenchant = "DE",
    equip   = "EQUIP",
    vendor  = "VEND",
}

--- QM-049: the chip's word for a verdict, so the item tooltip labels a decision
--- with exactly what the row shows. One source (TAG above).
function Main.VerdictTag(verdict)
    return TAG[verdict] or TAG.look
end

--- QM-093: the long word a tooltip line uses when the chip's abbreviation would
--- read as a code ("DE - Disenchant here: ..." says nothing a player can parse).
--- Falls back to the chip's own tag, so a verdict added later is never blank.
-- QM-256: the long word follows the route too -- the tooltip says BANK, VAULT
-- and STAY exactly where the row's chip does.
local WORD = { disenchant = "Disenchant", equip = "Equip", bank = "Vault",
    keep = "Stay", look = "Stay", mail = "Bank", auction = "Bank", vendor = "Vendor" }
function Main.VerdictWord(verdict)
    return WORD[verdict] or Main.VerdictTag(verdict)
end
local FALLBACK_ICON = 134400        -- INV_Misc_QuestionMark

-- Non-ASCII bytes are written as escapes so this file stays plain ASCII.
local DOT = "\194\183"              -- U+00B7 middle dot
local DASH = "\226\128\148"         -- U+2014 em dash
-- QM-070: the separator is ONE constant, and it is readable from the outside so
-- a suite can demand that the footer CTA, the footer note, the summary line and
-- the hint all draw THIS glyph. A middot in the footer and a bullet in the
-- summary is the same defect as two font flags in one band, in miniature.
Main.DOT = DOT

-- QM-256: the stops a chip click walks. The stop is named by the verdict it
-- WRITES, and a stop is reached from any verdict on the same route: a BANK stop
-- holds both mail and auction rows. Four stops everywhere --
--   normal toon  : STAY -> BANK -> DE -> VEND
--   bank alt     : STAY -> VAULT -> DE -> VEND   (it has no bank route to itself)
-- A stop whose category is switched off is not drawn and is no stop (QM-189).
local CYCLE_NORMAL = { "keep", "mail", "disenchant", "vendor" }
local CYCLE_BANKALT = { "keep", "bank", "disenchant", "vendor" }
-- Precomputed (never built per draw) and returned SHARED -- every reader only
-- iterates it.
local CYCLE_NO_BANK = {}
for _, v in ipairs(CYCLE_BANKALT) do
    if v ~= "bank" then CYCLE_NO_BANK[#CYCLE_NO_BANK + 1] = v end
end
--- QM-189: the bank switch, asked through Judge's one reader (never db.flags
--- itself), so a flag flipped in Settings is live on the next click.
local function BankOn()
    local judge = ns.Judge or Judge
    return type(judge) == "table" and type(judge.BankOn) == "function"
        and judge.BankOn() or false
end
--- QM-256: the one toon whose outgoing pile is its own vault (Alts' role store,
--- never a second copy of the name).
local function IsBankAlt()
    local alts = ns.Alts
    if type(alts) ~= "table" or type(alts.IsMe) ~= "function" then return false end
    local ok, me = pcall(alts.IsMe, alts, "bank")
    return ok and me == true
end
--- The chips this build draws and the cycle a click walks: the bank alt's four
--- (VAULT, not BANK) while the category is on, three while it is off.
local function CycleList()
    if IsBankAlt() then
        if BankOn() then return CYCLE_BANKALT end
        return CYCLE_NO_BANK
    end
    return CYCLE_NORMAL
end
--- QM-256: verdict -> its chip's route, and route -> the verdicts one mute chip
--- (and one section) covers. On Main, not chunk locals: this file is at the
--- 200-local cap check.js enforces.
Main.ROUTE_OF = { keep = "stay", look = "stay", mail = "bank", auction = "bank",
    bank = "vault", disenchant = "de", vendor = "vend", equip = "equip" }
Main.ROUTE_VERDICTS = { stay = { "keep", "look" }, bank = { "mail", "auction" },
    vault = { "bank" }, de = { "disenchant" }, vend = { "vendor" }, equip = { "equip" } }
function Main.RouteOf(verdict)
    return Main.ROUTE_OF[verdict] or verdict
end
--- QM-256: the section names the list uses. A section is a route (or a pile the
--- player must not act on), never a judge rule.
--- ...and a section that goes NOWHERE must not wear a route's word. The local
--- auction pile (the bank alt itself, or a toon with no bank alt set -- its hint
--- reads "no bank alt set - AH items stay here") is not the BANK route, so it
--- reads `Sell`: the summary's own token and the bulk button's word, side by
--- side with `Vendor` (which sells to the vendor, not the AH).
local SECTION_LABEL = {
    stay = "Stay", keep = "Stay", look = "Stay",
    auction = "Sell", bank = "Vault",
    disenchant = "DE", equip = "Equip",
    vendor = "Vendor",
    muted = "Muted",
}
-- Item quality (GetItemInfo's 3rd return, stored by Scan as entry.quality) ->
-- border colour. Poor/common stay a dim hairline: white on every row is noise.
local QUALITY_RGB = {
    [2] = { 0.118, 1.000, 0.000 }, [3] = { 0.000, 0.439, 0.867 },
    [4] = { 0.639, 0.208, 0.933 }, [5] = { 1.000, 0.502, 0.000 },
    [6] = { 0.902, 0.800, 0.502 }, [7] = { 0.000, 0.800, 1.000 },
}

-- View state. Session only: a /reload forgets it, SavedVariables never see it.
local collapsed = {}                -- section key -> true
local mutedVerdict = {}             -- verdict -> true (dimmed, listed under "Muted")
--- QM-094: a read-only view of the mute state, for the AH panel (mute is display
--- state and wins everywhere). It sits here, not by VerdictTag, because it has
--- to come after the local it reads.
function Main.IsMuted(verdict) return mutedVerdict[verdict] and true or false end
--- QM-256: one mute chip per ROUTE. Muting STAY dims both the keep and the look
--- rows -- a chip labelled STAY that dimmed only one of them would be a lie --
--- so the chip asks this, and a click toggles every verdict of the route.
function Main.MutedRoute(verdict)
    local route = Main.RouteOf(verdict)
    for _, v in ipairs(Main.ROUTE_VERDICTS[route] or { route }) do
        if mutedVerdict[v] then return true end
    end
    return false
end
local filterText = ""               -- lower-cased, trimmed
local selected = {}                 -- itemID -> true (session-only, never in SavedVariables)
local lastClickedID, lastClickedRowIdx
local visibleRows = {}              -- { itemID, widget, isMuted } in draw order
local pressDown                     -- { row, x, y } (screen px) while LeftButton is held on a row
local pendingDrag                   -- row whose drag has started but not yet moved 4px
local dragActive = false            -- true once the drag ghost is up
local dragRow                       -- the row the active drag started on
local suppressClick = false         -- a drag already settled this press: its mouse-up is not a click
local DRAG_PX = 4                   -- a press that moves less than this many px is a click, not a drag
-- QM-226: the floating collapse mark drags with the SAME press model (pressDown/
-- pendingDrag/suppressClick/MovedEnough and the one dragWatcher). This is the
-- only state it adds: the rows' engine is not running while the window is
-- hidden, so one boolean says which subject the watcher is holding.
local collapseDragging = false
local lastDrop = "none"             -- what the last drop did (or why it did nothing); /fac debug reads it
local data                          -- the last Analyze() result (what Render draws)
local layout                        -- what the last Render() drew (tests + /fac debug)
local warnedNoMail = false          -- the "no mail target" notice is said once
local mailAutoOpened = false        -- the mailbox put the window up (QM-010): what we put up, we mark
local mailboxBound = false          -- QM-088: the window is up WITH a mailbox; its session end takes it down
local foldsPending = false          -- QM-088: the next draw applies the open-state fold default

local function Pixel(region)
    local util = rawget(_G, "PixelUtil")
    if util and type(util.GetNearestPixelSize) == "function"
        and region and region.GetEffectiveScale then
        local ok, v = pcall(util.GetNearestPixelSize, 1, region:GetEffectiveScale() or 1, 1)
        if ok and type(v) == "number" and v > 0 then return v end
    end
    return 1
end

local function Solid(parent, layer, sublevel, col, alphaOverride)
    local t = parent:CreateTexture(nil, layer or "BACKGROUND", nil, math.max(-8, math.min(7, sublevel or 0)))
    t:SetTexture(WHITE8X8)
    ns.PaintTex(t, col, alphaOverride)
    return t
end

local function AddBorder(target, col, px)
    px = px or Pixel(target)
    local top = Solid(target, "BORDER", 7, col)
    top:SetPoint("TOPLEFT", target, "TOPLEFT", 0, 0)
    top:SetPoint("TOPRIGHT", target, "TOPRIGHT", 0, 0)
    top:SetHeight(px)

    local bottom = Solid(target, "BORDER", 7, col)
    bottom:SetPoint("BOTTOMLEFT", target, "BOTTOMLEFT", 0, 0)
    bottom:SetPoint("BOTTOMRIGHT", target, "BOTTOMRIGHT", 0, 0)
    bottom:SetHeight(px)

    local left = Solid(target, "BORDER", 7, col)
    left:SetPoint("TOPLEFT", top, "BOTTOMLEFT", 0, 0)
    left:SetPoint("BOTTOMLEFT", bottom, "TOPLEFT", 0, 0)
    left:SetWidth(px)

    local right = Solid(target, "BORDER", 7, col)
    right:SetPoint("TOPRIGHT", top, "BOTTOMRIGHT", 0, 0)
    right:SetPoint("BOTTOMRIGHT", bottom, "TOPRIGHT", 0, 0)
    right:SetWidth(px)

    return { top, bottom, left, right }
end

local function Shadow(fs)
    fs:SetShadowOffset(1, -1)
    fs:SetShadowColor(0, 0, 0, 0.6)
end

local function SetTitle(text)
    if titleFS then titleFS:SetText(text or "Facteur") end
end

local function Name_of(entry)
    if entry.name and entry.name ~= "" then return entry.name end
    local link = entry.link
    if type(link) == "string" then
        local n = link:match("%[(.-)%]")
        if n then return n end
    end
    return "item " .. tostring(entry.itemID or "?")
end
Main.NameOf = Name_of

local function Truncate(s, max)
    if #s <= max then return s end
    return s:sub(1, max - 1) .. "..."
end

--- QM-095: how wide `s` draws in `fs`'s own font, or nil when the face cannot be
--- measured (FontString:GetStringWidth is on 16001, SimpleFontStringAPI). 16001
--- has no "measure this string" call, so set it, read it and put the old text
--- back; the caller sets the final text right after.
local function TextWidth(fs, s)
    if type(fs) ~= "table" or type(fs.GetStringWidth) ~= "function"
        or type(fs.SetText) ~= "function" or type(fs.GetText) ~= "function" then
        return nil
    end
    local old = fs:GetText()
    local set = pcall(fs.SetText, fs, s)
    local ok, w
    if set then ok, w = pcall(fs.GetStringWidth, fs) end
    pcall(fs.SetText, fs, old or "")
    if ok and type(w) == "number" and w > 0 then return w end
    return nil
end

--- QM-095: the widest whole-character prefix of `s` that measures inside `box`,
--- ended with "..." when anything had to go. A string that already fits is
--- returned untouched; a face that cannot be measured returns `s` (so a
--- missing GetStringWidth can never blank a row). Each step drops the last
--- whole character -- a UTF-8 continuation byte (0x80-0xBF) is never left
--- alone, so a multibyte name is not cut in half.
local function Fit(fs, s, box)
    if type(s) ~= "string" or s == "" or not box or box <= 0 then return s end
    local w = TextWidth(fs, s)
    if not w or w <= box then return s end
    local dots = "..."
    local dw = TextWidth(fs, dots) or 0
    local n = #s
    while n > 1 do
        n = n - 1
        while n > 1 do
            local b = s:byte(n + 1)
            if b and b >= 0x80 and b < 0xC0 then n = n - 1 else break end
        end
        local cut = s:sub(1, n)
        local cw = TextWidth(fs, cut)
        if cw and cw + dw <= box then return cut .. dots end
    end
    return dots
end

local function ShiftDown()
    local fn = rawget(_G, "IsShiftKeyDown")
    return type(fn) == "function" and fn() and true or false
end

local function CtrlDown()
    local fn = rawget(_G, "IsControlKeyDown")
    return type(fn) == "function" and fn() and true or false
end

local function AltDown()
    local fn = rawget(_G, "IsAltKeyDown")
    return type(fn) == "function" and fn() and true or false
end

local function InCombat()
    local fn = rawget(_G, "InCombatLockdown")
    if type(fn) ~= "function" then return false end
    local ok, locked = pcall(fn)
    return ok and locked and true or false
end

local function ScaleOf(region)
    if region and region.GetEffectiveScale then
        local ok, s = pcall(region.GetEffectiveScale, region)
        if ok and type(s) == "number" and s > 0 then return s end
    end
    return 1
end

local function CursorPos(region)
    local fn = rawget(_G, "GetCursorPosition")
    if type(fn) ~= "function" then return 0, 0 end
    local ok, x, y = pcall(fn)
    if not ok or type(x) ~= "number" or type(y) ~= "number" then return 0, 0 end
    local s = ScaleOf(region)
    return x / s, y / s
end

--- The cursor in raw screen pixels (the 4px click-vs-drag test is in pixels,
--- not in UI units, so it feels the same at any UI scale).
local function RawCursor()
    local fn = rawget(_G, "GetCursorPosition")
    if type(fn) ~= "function" then return 0, 0 end
    local ok, x, y = pcall(fn)
    if not ok or type(x) ~= "number" or type(y) ~= "number" then return 0, 0 end
    return x, y
end

--- Has the cursor moved DRAG_PX or more since the press that started on `row`?
local function MovedEnough(press)
    if not press then return true end        -- no press recorded (OnDragStart on its own): it IS a drag
    local x, y = RawCursor()
    local dx, dy = x - press.x, y - press.y
    return (dx * dx + dy * dy) >= DRAG_PX * DRAG_PX
end

local function CursorInWindow()
    if not frame then return false end
    local getL, getR, getB, getT = frame.GetLeft, frame.GetRight, frame.GetBottom, frame.GetTop
    if not (getL and getR and getB and getT) then return true end
    local okL, l = pcall(getL, frame)
    local okR, r = pcall(getR, frame)
    local okB, b = pcall(getB, frame)
    local okT, t = pcall(getT, frame)
    if not (okL and okR and okB and okT and l and r and b and t) then return true end
    local cx, cy = CursorPos(frame)
    return cx >= l and cx <= r and cy >= b and cy <= t
end

-- Forever 16001 uses GetMouseFoci() (returns a table); keep GetMouseFocus as
-- a fallback via rawget for legacy stubs.
local function MouseFoci()
    local fn = rawget(_G, "GetMouseFoci")
    if type(fn) == "function" then
        local ok, list = pcall(fn)
        if ok and type(list) == "table" then return list end
    end
    local legacy = rawget(_G, "GetMouseFocus")
    if type(legacy) == "function" then
        local ok, f = pcall(legacy)
        if ok and f then return { f } end
    end
    return {}
end

--- What the list calls a row's verdict: anything unknown reads as "look".
local function VerdictOf(row)
    local v = type(row) == "table" and row.verdict
    if COLOR[v] then return v end
    return "look"
end

--- "aarrggbb" -> r, g, b in 0..1.
local function HexRGB(hex)
    local r, g, b = tostring(hex):match("^%x%x(%x%x)(%x%x)(%x%x)$")
    return tonumber(r or "ff", 16) / 255, tonumber(g or "ff", 16) / 255, tonumber(b or "ff", 16) / 255
end

--- A 44x18 flat chip. `kind` "Button" is clickable; "Frame" only draws (it
--- must not eat the click meant for the section header under it).
--- QM-247: `name` is optional, and the ITEMS filter chips pass one -- a frame the
--- player can see through a faded window has to answer for itself by name in
--- tools/harness/qm247.lua, so the next leak is a FAIL and not a screenshot.
local function MakeChip(parent, kind, name)
    local chip = CreateFrame(kind, name, parent)
    chip:SetSize(CHIP_W, CHIP_H)

    chip.bg = Solid(chip, "BACKGROUND", -4, C.panelAlt)
    chip.bg:SetAllPoints(chip)
    AddBorder(chip, C.borderControl, Pixel(chip))

    chip.label = Main.Px(ns.FontString(chip, nil, "OVERLAY", "GameFontNormalSmall"), "meta")
    chip.label:SetPoint("CENTER", chip, "CENTER", 0, 0)
    chip.label:SetJustifyH("CENTER")
    chip.label:SetWordWrap(false)
    Shadow(chip.label)

    if kind == "Button" then
        -- QM-095: a HIGHLIGHT texture paints over the OVERLAY label; the wash
        -- sits on BACKGROUND above chip.bg (-4), under the label. A plain layer
        -- is not hover-driven the way HIGHLIGHT is, so it starts hidden and
        -- ChipTip's OnEnter/OnLeave show and hide it.
        local hl = chip:CreateTexture(nil, "BACKGROUND", nil, -3)
        hl:SetTexture(WHITE8X8)
        ns.PaintTex(hl, C.hover)
        hl:SetAllPoints(chip)
        hl:Hide()
        chip.hover = hl
        -- QM-013: pressed wash while the button is held (verdict colours are
        -- untouched -- PaintChip keeps repainting them).
        if ns.Skin then ns.Skin.ChipPress(chip) end
    elseif chip.EnableMouse then
        chip:EnableMouse(false)
    end
    return chip
end

--- TAG[verdict] in COLOR[verdict], on a faint wash of the same colour.
local function PaintChip(chip, verdict)
    local color = COLOR[verdict] or COLOR.look
    chip.label:SetText(("|c%s%s|r"):format(color, TAG[verdict] or "?"))
    local r, g, b = HexRGB(color)
    ns.PaintTex(chip.bg, { r, g, b, 0.16 })   -- a verdict wash: not the theme's, never repainted by it
end

local function ChipTip(chip, lines)
    chip:SetScript("OnEnter", function(self)
        if self and self.hover then self.hover:Show() end   -- QM-095: the wash is a BACKGROUND texture now
        if not GameTooltip then return end
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        for _, line in ipairs(lines) do
            GameTooltip:AddLine(line, ns.Shade(C.textDim))
        end
        if InCombat() then
            GameTooltip:AddLine("Disabled in combat", ns.Shade(C.textMuted))
        end
        GameTooltip:Show()
    end)
    chip:SetScript("OnLeave", function(self)
        if self and self.hover then self.hover:Hide() end
        if GameTooltip then GameTooltip:Hide() end
    end)
end

--- One reusable row: 16px icon (quality border) | name + xN | reason | verdict
--- chip. Word wrap OFF everywhere. Positioned by Render, not here.
local function RowAt(i)
    local row = rowPool[i]
    if not row then
        row = CreateFrame("Frame", nil, content)
        row:EnableMouse(true)
        row:RegisterForDrag("LeftButton")

        -- QM-095: the hover wash used to be a HIGHLIGHT texture, which paints
        -- OVER the OVERLAY name/reason/hint. BACKGROUND -4 sits above the stripe
        -- (-6) and the selection wash (-5) and under every fontstring.
        local hl = row:CreateTexture(nil, "BACKGROUND", nil, -4)
        hl:SetTexture(WHITE8X8)
        ns.PaintTex(hl, C.hover)
        hl:SetAllPoints(row)
        hl:Hide()
        row.hover = hl

        row.selBg = Solid(row, "BACKGROUND", -5, C.selBg)
        row.selBg:SetAllPoints(row)
        row.selBg:Hide()
        row.selBorder = AddBorder(row, C.accent, Pixel(row))
        for _, edge in ipairs(row.selBorder) do edge:Hide() end

        -- 18px quality-coloured square behind a 16px icon = a 1px border.
        row.iconBorder = Solid(row, "BORDER", 0, { 1, 1, 1, 1 })
        row.iconBorder:SetSize(18, 18)
        row.iconBorder:SetPoint("LEFT", row, "LEFT", 8, 0)

        row.icon = row:CreateTexture(nil, "ARTWORK")
        row.icon:SetSize(16, 16)
        row.icon:SetPoint("LEFT", row, "LEFT", 9, 0)
        row.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)

        -- The verdict chip: left-click = next verdict, shift = previous,
        -- right-click = the same menu as right-clicking the row.
        row.chip = MakeChip(row, "Button")
        row.chip:SetPoint("RIGHT", row, "RIGHT", -10, 0)
        row.chip:RegisterForClicks("LeftButtonUp", "RightButtonUp")
        row.chip:SetScript("OnClick", function(_, button)
            if button == "RightButton" then
                if OpenMenu then OpenMenu(row) end
            else
                Main.ClickChip(row, ShiftDown())
            end
        end)
        ChipTip(row.chip, { "Click: next verdict   Shift-click: previous",
            "Right-click: more choices" })

        row.reason = Main.Px(ns.FontString(row, nil, "OVERLAY", "GameFontNormalSmall"), "meta")
        row.reason:SetPoint("RIGHT", row.chip, "LEFT", -8, 0)
        row.reason:SetWidth(REASON_W)
        row.reason:SetJustifyH("RIGHT")
        row.reason:SetWordWrap(false)
        row.reason:SetNonSpaceWrap(false)
        ns.PaintText(row.reason, C.textMuted)
        Shadow(row.reason)

        row.label = Main.Px(ns.FontString(row, nil, "OVERLAY", "GameFontNormalSmall"), "body")
        row.label:SetJustifyH("LEFT")
        row.label:SetWordWrap(false)
        row.label:SetNonSpaceWrap(false)
        ns.PaintText(row.label, C.text)
        Shadow(row.label)

        -- QM-012: what the destination already holds, under the item name. A
        -- hint only -- it never hides a row or blocks a click. Empty and hidden
        -- unless the last scan found a stocked target for this mail row.
        row.hint = Main.Px(ns.FontString(row, nil, "OVERLAY", "GameFontNormalSmall"), "meta")
        row.hint:SetJustifyH("LEFT")
        row.hint:SetWordWrap(false)
        row.hint:SetNonSpaceWrap(false)
        ns.PaintText(row.hint, C.textDim)
        row.hint:Hide()

        row:SetScript("OnEnter", function(self)
            if self.hover then self.hover:Show() end   -- QM-095: a BACKGROUND wash is not hover-driven
            local e = self.__entry
            if not e or not GameTooltip then return end
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            if type(e.link) == "string" then
                GameTooltip:SetHyperlink(e.link)
            else
                GameTooltip:AddLine(Name_of(e), 1, 1, 1)
            end
            GameTooltip:AddLine(tostring(self.__reason or ""), ns.Shade(C.textDim))
            if type(self.__hint) == "string" then
                GameTooltip:AddLine(self.__hint, ns.Shade(C.textDim))
            end
            GameTooltip:Show()
        end)
        row:SetScript("OnLeave", function(self)
            if self and self.hover then self.hover:Hide() end
            if GameTooltip then GameTooltip:Hide() end
        end)
        row:SetScript("OnMouseDown", function(self, button)
            if button == "LeftButton" then
                local x, y = RawCursor()
                pressDown = { row = self, x = x, y = y }
                suppressClick = false
            end
        end)
        -- The engine says "a drag started". Under 4px of movement it is still
        -- a click in the making: wait for the cursor to move (dragWatcher), or
        -- for the release, which then counts as a click.
        row:SetScript("OnDragStart", function(self)
            if InCombat() then return end
            if self.chip and self.chip.IsMouseOver and self.chip:IsMouseOver() then return end
            if pressDown and pressDown.row == self and not MovedEnough(pressDown) then
                pendingDrag = self
                if dragWatcher then dragWatcher:Show() end
                return
            end
            if BeginDrag then BeginDrag(self) end
        end)
        row:SetScript("OnDragStop", function(self)
            if FinishDrag then FinishDrag(self) end
        end)
        -- The engine may deliver OnMouseUp before or after OnDragStop; whichever
        -- comes first settles the press, the other one finds nothing to do.
        row:SetScript("OnMouseUp", function(self, button)
            if button == "RightButton" then
                pressDown, pendingDrag = nil, nil
                if OpenMenu then OpenMenu(self) end
            elseif button == "LeftButton" then
                if dragActive or pendingDrag == self then
                    if FinishDrag then FinishDrag(self) end
                elseif not suppressClick then
                    if HideMenu then HideMenu() end
                    if ClickRow then ClickRow(self) end
                end
                suppressClick = false
                pressDown = nil
                if dragWatcher then dragWatcher:Hide() end
            end
        end)
        row:SetScript("OnHide", function(self)
            if self.hover then self.hover:Hide() end
            if pressDown and pressDown.row == self then pressDown = nil end
            if pendingDrag == self then
                pendingDrag = nil
                if dragWatcher then dragWatcher:Hide() end
            end
        end)

        rowPool[i] = row
    end
    -- QM-095: the pool outlives a uiScale change, so the height and the two-line
    -- block are laid out on EVERY call. The label is the TOP of the block and
    -- carries the same width the fit measures against (L.label); the hint hangs
    -- under it. 33 = icon LEFT 9 + 16 wide + 8, as L.label's comment says.
    -- QM-197: the two widths come from the ONE derived table, so a resized window
    -- widens the name column on the next draw instead of keeping 592/289.
    local rowH, labelBox, lineGap, _, topPad = Main.RowBox()
    row:SetSize(L.content, rowH)
    -- QM-218: the quality ring is ONE DEVICE pixel on every side; derive its
    -- plate and its left edge from the icon's own 16 and the live scale.
    local rim = 1
    local plate = 18
    if ns.Skin and type(ns.Skin.IconRing) == "function" then
        rim, plate = ns.Skin.IconRing(16)
    end
    row.iconBorder:SetSize(plate, plate)
    -- QM-095: the chip and the reason ride the NAME line, not the row's middle
    -- -- the label is the top of the centred two-line block, so the row's
    -- centre is (topPad + labelBox/2) above it. The reason hangs off the chip.
    row.chip:ClearAllPoints()
    row.chip:SetPoint("RIGHT", row, "RIGHT", -10, rowH / 2 - topPad - labelBox / 2)
    -- QM-095: the icon and its quality border ride the name line too -- the row's
    -- centre is (topPad + labelBox/2) above it, and these three used to line up
    -- only because everything took the row's middle.
    row.iconBorder:ClearAllPoints()
    row.iconBorder:SetPoint("LEFT", row, "LEFT", 9 - rim, rowH / 2 - topPad - labelBox / 2)
    row.icon:ClearAllPoints()
    row.icon:SetPoint("LEFT", row, "LEFT", 9, rowH / 2 - topPad - labelBox / 2)
    row.label:ClearAllPoints()
    row.label:SetWidth(L.label)
    row.label:SetPoint("TOPLEFT", row, "TOPLEFT", 33, -topPad)
    row.hint:ClearAllPoints()
    row.hint:SetWidth(L.label)
    row.hint:SetPoint("TOPLEFT", row.label, "BOTTOMLEFT", 0, -lineGap)
    return row
end

--- One reusable section header: caret | chip | label | (count). A click folds
--- or unfolds the section; shift-click selects all rows in that section.
local function HeaderAt(i)
    local h = headerPool[i]
    if not h then
        h = CreateFrame("Button", nil, content)
        h:SetSize(L.content, HEAD_ROW_H)
        h.__isSectionHeader = true

        local bg = Solid(h, "BACKGROUND", -3, C.panelAlt)
        bg:SetAllPoints(h)
        local hl = h:CreateTexture(nil, "HIGHLIGHT")
        hl:SetTexture(WHITE8X8)
        ns.PaintTex(hl, C.hover)
        hl:SetAllPoints(h)

        -- QM-017: Hairline's open chevron with its dart (UI/Skin.lua), not a text
        -- glyph. The FontString below stays as the fallback if the skin layer is
        -- ever absent; PaintHeader turns whichever one exists.
        if ns.Skin and ns.Skin.Caret then
            h.caret = ns.Skin.Caret(h)
        else
            h.caret = Main.Px(ns.FontString(h, nil, "OVERLAY", "GameFontNormal"), "header")
            h.caret:SetPoint("LEFT", h, "LEFT", 12, 0)
            h.caret:SetWidth(12)
            h.caret:SetJustifyH("LEFT")
            ns.PaintText(h.caret, C.textDim)
        end

        h.chip = MakeChip(h, "Frame")
        h.chip:SetPoint("LEFT", h, "LEFT", 30, 0)

        h.label = Main.Px(ns.FontString(h, nil, "OVERLAY", "GameFontNormal"), "header")
        h.label:SetPoint("LEFT", h.chip, "RIGHT", 12, 0)
        h.label:SetJustifyH("LEFT")
        h.label:SetWordWrap(false)
        -- QM-115: the section header is back on the text ramp (textSection, the
        -- white .41 step). QM-036 had given it the accent; that was the accent's
        -- extra job and it is gone -- the accent is live value chips, the active
        -- view switch and the chart's bars, never a header. The chip, the count,
        -- the caret, the underline and the click/drop handlers do not move.
        ns.PaintText(h.label, C.textSection)
        Shadow(h.label)

        h.count = Main.Px(ns.FontString(h, nil, "OVERLAY", "GameFontNormalSmall"), "meta")
        h.count:SetPoint("LEFT", h.label, "RIGHT", 6, 0)
        h.count:SetJustifyH("LEFT")
        ns.PaintText(h.count, C.textDim)

        -- QM-013: a faint accent rule under the header and a pill behind the
        -- count. The label, caret, chip and click handler stay QM-008's own.
        if ns.Skin then ns.Skin.HeaderPolish(h) end

        h:SetScript("OnClick", function(self)
            local key = self.__key
            if not key then return end
            if filterBox and filterBox.HasFocus and filterBox:HasFocus() then
                filterBox:ClearFocus()
            end
            if HideMenu then HideMenu() end
            if ShiftDown() then
                if SelectSection then SelectSection(self.__rows) end
                return
            end
            if collapsed[key] then collapsed[key] = nil else collapsed[key] = true end
            Render()
        end)
        -- QM-018: a bag item released here classifies it for this section (the
        -- stock OnReceiveDrag drop script; the handler is Main.HeaderDrop).
        h:SetScript("OnReceiveDrag", function(self) Main.HeaderDrop(self) end)
        headerPool[i] = h
    end
    return h
end

-- ---------------------------------------------------------- the chip cycle

local function MailboxOpen()
    local f = rawget(_G, "MailFrame") or rawget(_G, "SendMailFrame")
    if type(f) ~= "table" then return false end
    local ok, shown = pcall(f.IsShown, f)
    return ok and shown and true or false
end

--- Who a chip click mails an item to: the bank alt. QM-031 removed the
--- profession roles, so the bank alt is the only configured destination; a
--- stale profession entry left in ns.db.roles is never read. Never the toon
--- you are on. nil = no toon is configured, so MAIL cannot be offered.
local function MailTargetFor(entry)
    local me = ns.PlayerName and ns.PlayerName() or ""
    local function usable(name)
        return type(name) == "string" and name ~= "" and not ns.SameToon(name, me)
    end
    local bank = Alts:Bank()
    if usable(bank) then return bank end
    for _, role in ipairs(Alts:Assigned()) do
        if usable(role.name) then return role.name end
    end
    return nil
end

--- QM-093: where a chip click sends a disenchant item: the enchanter, when the
--- configuration names ANOTHER toon; nil when this toon IS the enchanter (do it
--- here) or when nobody is set. A soulbound item is always "here" -- the mailbox
--- refuses it, which is the same rule QM-092's automatic route uses.
local function DisenchantTarget(entry)
    if type(entry) == "table" and entry.bound then return nil end
    local ench = Alts and Alts.Enchanter and Alts:Enchanter()
    local me = ns.PlayerName and ns.PlayerName() or ""
    if type(ench) == "string" and ench ~= "" and not ns.SameToon(ench, me) then return ench end
    return nil
end
Main.DisenchantTarget = DisenchantTarget

--- Where one chip click takes an item: verdict, mailTarget (nil unless mail).
--- QM-256: STAY -> BANK -> DE -> VEND (bank alt: STAY -> VAULT -> DE -> VEND);
--- shift walks it backwards. A row already on a stop's ROUTE starts from that
--- stop, so an AH row advances to DE instead of wrapping round to STAY. MAIL is
--- skipped (and said so once) when no toon can receive. nil = nowhere.
function Main.NextVerdict(entry, current, backwards)
    -- QM-189: the walked list is the flag's own (CycleList), so a switched-off
    -- BANK is never a stop and `current = "bank"` with the flag off just starts
    -- the walk from the top -- exactly today's behaviour.
    local list = CycleList()
    local route = Main.RouteOf(current)
    local at
    for i, v in ipairs(list) do
        if Main.RouteOf(v) == route then at = i end
    end
    at = at or #list                   -- unknown: the first forward click lands on keep
    local step = backwards and -1 or 1
    for _ = 1, #list - 1 do
        at = ((at - 1 + step) % #list) + 1
        local v = list[at]
        if v == "mail" then
            local to = MailTargetFor(type(entry) == "table" and entry or {})
            if to then return "mail", to end
            if not warnedNoMail then
                warnedNoMail = true
                ns.Print("no mail target is set, so the chip skips MAIL. Name a toon in Who is who (/fs) to turn it on.")
            end
        elseif v == "disenchant" then
            return "disenchant", DisenchantTarget(type(entry) == "table" and entry or {})
        else
            return v
        end
    end
    return nil
end

--- QM-031: the "Mail to..." candidate list is the bank alt plus the names the
--- player has actually used (ns.db.known -- typed once, /fac who, a mail sender).
--- The profession role entries an older save still carries are NOT read.
local function MailCandidates()
    local out, seen = {}, {}
    local me = ns.PlayerName and ns.PlayerName() or ""
    local function add(name)
        if type(name) ~= "string" then return end
        name = name:match("^%s*(.-)%s*$"):gsub("%s+", " ")
        if name == "" or ns.SameToon(name, me) then return end
        local key = name:lower()
        if seen[key] then return end
        seen[key] = true
        out[#out + 1] = name
    end
    local bank = Alts and Alts:Bank()
    if bank then add(bank) end
    if Alts and Alts.Assigned then
        for _, role in ipairs(Alts:Assigned()) do add(role.name) end
    end
    if type(ns.db) == "table" and type(ns.db.known) == "table" then
        local names = {}
        for name in pairs(ns.db.known) do
            if type(name) == "string" then names[#names + 1] = name end
        end
        table.sort(names)
        for _, name in ipairs(names) do add(name) end
    end
    return out
end
Main.MailCandidates = MailCandidates

--- One function used by everything (chip, menu, bulk bar, drag): loops
--- Judge:SetOverride, one Refresh() at the end, and one summary chat line
--- ("12 items -> mail to Coppergate"). Returns how many items took the verdict.
--- `singleLabel` keeps the one-item line the chip always printed ("Linen -> AH").
local DEST_WORD = { keep = "stay", look = "stay", auction = "bank", disenchant = "DE",
    bank = "vault", vendor = "vendor" }
--- QM-256: one composition point for "where this letter goes". The bank alt is
--- the BANK; any other named toon (an enchanter, a manual mail override) is a
--- SEND -- a disenchant row routed to the enchanter must never read "Bank to".
function Main.DestLabel(to)
    local name = tostring(to or "?")
    local alts = ns.Alts
    local bank = type(alts) == "table" and type(alts.Bank) == "function" and alts:Bank() or nil
    if type(bank) == "string" and bank ~= "" and ns.SameToon(bank, name) then
        return "Bank to " .. name
    end
    return "Send to " .. name
end
function ns.ApplyVerdict(itemIDs, verdict, to, singleLabel)
    if type(itemIDs) ~= "table" or #itemIDs == 0 then return 0 end
    local judge = ns.Judge or Judge
    if not (judge and judge.SetOverride) then return 0 end
    local applied, refused, lastWhy, seen = 0, 0, nil, {}
    for _, id in ipairs(itemIDs) do
        if not seen[id] then
            seen[id] = true
            local ok, why = judge:SetOverride(id, verdict, to)
            if ok then
                applied = applied + 1
            else
                refused = refused + 1
                lastWhy = why
            end
        end
    end
    if applied == 0 then
        if lastWhy then ns.Print(lastWhy) end
        return 0
    end
    if Main.Refresh then Main.Refresh() end
    local tail = refused > 0 and (" (%d refused: %s)"):format(refused, tostring(lastWhy)) or ""
    if applied == 1 and refused == 0 and type(singleLabel) == "string" and singleLabel ~= "" then
        local tag = TAG[verdict] or tostring(verdict)
        ns.Print(("%s -> %s%s"):format(singleLabel, tag, to and (" " .. to) or ""))
    else
        local dest = (verdict == "mail" and to) and Main.DestLabel(to)
            or DEST_WORD[verdict] or tostring(verdict)
        ns.Print(("%d %s -> %s%s"):format(applied, applied == 1 and "item" or "items", dest, tail))
    end
    return applied
end

--- A chip click on a row: set the override, then redraw. The item lands in its
--- new section on that Refresh. Disabled in combat.
function Main.ClickChip(row, backwards)
    if InCombat() then return end
    local e = row and row.__entry
    if type(e) ~= "table" or not e.itemID then return end
    -- QM-183: an EQUIP row is a floor, not a suggestion. A chip click that
    -- walked off it would be the per-item escape this card leaves to its own
    -- card, so the press says the gate and changes nothing.
    if row.__verdict == "equip" then
        local equip = ns.Equip
        local gate = type(equip) == "table" and type(equip.Gate) == "function"
            and equip.Gate(e.itemID) or nil
        ns.Print(gate or "it is in an equipment set")
        return
    end
    local verdict, to = Main.NextVerdict(e, row.__verdict, backwards)
    if not verdict then return end
    if HideMenu then HideMenu() end
    ns.ApplyVerdict({ e.itemID }, verdict, to, Name_of(e))
end

-- ------------------------------------------------------------ the numbers

--- Run a function without its ns.Call misses moving the /fac debug counters.
local function Quiet(fn, ...)
    if type(ns.Silent) == "function" then return ns.Silent(fn, ...) end
    return pcall(fn, ...)
end

--- QM-029: the destination a row is actually mailed to -- a mail row, or an
--- auction row the bank-alt rule routed (Judge owns that rule; this is only a
--- safe read of it, since Main might load over an older Judge during a hotfix
--- copy).
local function DeliveryTo(r)
    local Judge = ns.Judge
    if Judge and Judge.DeliveryTo then
        local to = Judge.DeliveryTo(r)
        if to then return to end
        -- A mail row with no usable target still files under "?" (unchanged).
        if type(r) == "table" and VerdictOf(r) == "mail" then return "?" end
        return nil
    end
    if type(r) == "table" and VerdictOf(r) == "mail" then
        local to = r.to
        if type(to) == "string" and to ~= "" then return to end
        return "?"
    end
end

--- Mail targets of a verdict list, biggest pile first (ties: name), and the
--- row count per target. A mail row with no target files under "?".
local function MailTargets(rows)
    local targets, counts, rank = {}, {}, {}
    for _, r in ipairs(rows) do
        -- QM-029: an auction row the bank-alt rule routed rides the same Fill,
        -- so it counts exactly like a mail row (and names the bank alt).
        local to = DeliveryTo(r)
        if to then
            if not counts[to] then
                counts[to] = 0
                targets[#targets + 1] = to
            end
            -- QM-021: a floor row is one recipient's share, drawn from `parts`
            -- bag stacks; the pile is counted in the stacks Fill will attach.
            counts[to] = counts[to] + ((type(r.parts) == "table" and #r.parts > 0) and #r.parts or 1)
            -- ...and a tie goes to whoever the floor's allocation served first.
            local fr = tonumber(r.fillRank)
            if fr and (not rank[to] or fr < rank[to]) then rank[to] = fr end
        end
    end
    table.sort(targets, function(a, b)
        if counts[a] ~= counts[b] then return counts[a] > counts[b] end
        local ra, rb = rank[a] or 1e9, rank[b] or 1e9
        if ra ~= rb then return ra < rb end
        return a:lower() < b:lower()
    end)
    return targets, counts
end

--- Count one scan: per-verdict totals, mail piles, and what the AH + vendor
--- piles are worth when a price is known. An "item" is one bag stack, which is
--- what a row is -- except a FLOORED item (QM-021), which is one row per
--- recipient share (`row.units`, `row.parts`) plus one keep row for what stays.
---
--- QM-034: is this a quest row? Judge sets `row.questItem` on the ones it
--- judged keep/"Quest item", and the scan also marks the ENTRY itself
--- (`entry.quest` = "item", or class 12 = the Quest item class -- the same two
--- witnesses Judge's own skip rule uses). Reading both keeps a stale saved
--- classification (a quest row the player re-classified before this rule
--- existed) from resurrecting the row as a mail or vendor line.
local function IsQuestRow(r)
    if type(r) ~= "table" then return false end
    if r.questItem then return true end
    local e = type(r.entry) == "table" and r.entry or nil
    return e ~= nil and (e.quest ~= nil or e.classID == 12)
end

--- QM-034: quest items are never in any count (the player: "they should never
--- be shown in QM"), so the filter is unconditional -- there is no setting to
--- read, and a stale quest-items key in an old save cannot bring them back.
--- The window draws, the summary bar, the mail piles and /fac mail (FillMail)
--- all read this one list, so they cannot disagree; /fac debug walks Judge.last
--- instead and still shows every row (state truth).
local function ShownRows(rows)
    if type(rows) ~= "table" then return rows end
    local out = {}
    for _, r in ipairs(rows) do
        if not IsQuestRow(r) then out[#out + 1] = r end
    end
    return out
end

--- QM-017: one display row per itemID per destination. The stacks are summed
--- (group.total) and counted (group.stacks); the row keeps the first stack's
--- entry, so its icon, link, name and quality are that item's, once.
--- DISPLAY ONLY. Judge still emits one row per stack, /fac debug still walks every
--- stack, and Fill re-scans the bags and mails stack by stack -- nothing here
--- mails, moves, destroys or rescans. Keyed on itemID + verdict + to, so a group
--- only merges rows that were already going to the same section; muted sections
--- are applied after this, in BuildSections.
local function GroupRows(rows)
    local out, byKey = {}, {}
    for _, r in ipairs(rows) do
        local e = type(r.entry) == "table" and r.entry or {}
        local key
        if e.itemID ~= nil then
            key = tostring(e.itemID) .. "|" .. VerdictOf(r) .. "|" .. tostring(r.to)
        end
        local g = key and byKey[key] or nil
        if g and type(g.group) == "table" then
            g.group.stacks = g.group.stacks + 1
            g.group.total = g.group.total + (tonumber(r.units) or tonumber(e.count) or 1)
        else
            -- A junk row (a string, an empty table) is passed through untouched:
            -- the window already tolerates it, and grouping must not add a way
            -- to throw on a bad scan.
            local copy = r
            if type(r) == "table" then
                copy = {}
                for k, v in pairs(r) do copy[k] = v end
                copy.group = { stacks = 1, total = tonumber(r.units) or tonumber(e.count) or 1 }
            end
            out[#out + 1] = copy
            if key and type(copy) == "table" then byKey[key] = copy end
        end
    end
    return out
end

--- The coin the AH + vendor piles are worth, summed over every BAG STACK (a
--- group's second stack still sells for its own coin, so this reads the
--- ungrouped rows and keeps the money exact).
local function PileValue(rows)
    local value = 0
    for _, r in ipairs(rows) do
        local v = VerdictOf(r)
        local e = type(r.entry) == "table" and r.entry or {}
        if v == "auction" and ns.Prices and ns.Prices.Compare then
            -- net after the AH cut for the whole stack; present even when the
            -- verdict was forced and the price rule would not have chosen it.
            local ok, _, net = Quiet(ns.Prices.Compare, ns.Prices, e)
            if ok and tonumber(net) and tonumber(net) > 0 then value = value + tonumber(net) end
        elseif v == "vendor" then
            value = value + (tonumber(e.sellPrice) or 0) * (tonumber(e.count) or 1)
        end
    end
    return value
end

local function Analyze(rows)
    local all = ShownRows(rows)
    rows = GroupRows(all)
    local d = { rows = rows, total = #rows, value = 0,
        -- QM-183: `equip` is a key here or the first set item aborts the whole
        -- Build (counts[v] + 1 on a nil). Order mirrors the draw: equip first.
        counts = { equip = 0, keep = 0, bank = 0, mail = 0, auction = 0,
            disenchant = 0, vendor = 0, look = 0, muted = 0 } }
    -- 0.19.5: a muted verdict's rows are drawn under "Muted", so they count under
    -- "Muted" and not under their own verdict, and they are not mail targets. The
    -- summary bar, the mail button, the section badges and the list all read this
    -- one pass, so they can no longer disagree.
    local counted = {}
    for _, r in ipairs(rows) do
        local v = VerdictOf(r)
        if mutedVerdict[v] then
            d.counts.muted = d.counts.muted + 1
        else
            d.counts[v] = d.counts[v] + 1
            counted[#counted + 1] = r
        end
    end
    d.value = PileValue(all)
    d.targets, d.targetCount = MailTargets(counted)
    -- QM-029: the summary's "mail N" is what Fill will send, so the auction
    -- rows the bank-alt rule routed count there beside the mail ones -- the
    -- number and the target list next to it can never disagree. QM-093: a
    -- disenchant row the enchanter rule routed rides the same Fill, so it counts
    -- there too -- and keeps its own "DE n" token (a row can be in both numbers,
    -- exactly like a routed AH row today; nothing is counted twice in one token).
    for _, r in ipairs(counted) do
        local v = VerdictOf(r)
        if (v == "auction" or v == "disenchant") and DeliveryTo(r) then
            d.counts.mail = d.counts.mail + 1
        end
    end
    return d
end

--- "58 items . stay 17 . bank 31 (Coppergate 18, Brigid 13) . sell 4 . de 2
--- . vend 6 . ~14g 22s" -- the whole bag, never the filtered view.
--- QM-256: the tokens are the chips' own words. keep and look are ONE quantity
--- (STAY); the mail token is BANK; the bank verdict's pile is VAULT; the sale
--- pile is SELL -- a quantity the AH tab posts, not a second route.
local function SummaryText(d)
    local n = d.total
    if n == 0 then return "0 items" end
    local mail = ("bank %d"):format(d.counts.mail)
    if d.counts.mail > 0 then
        local parts = {}
        for _, to in ipairs(d.targets) do
            parts[#parts + 1] = ("%s %d"):format(to, d.targetCount[to])
        end
        mail = mail .. " (" .. table.concat(parts, ", ") .. ")"
    end
    local out = {
        n == 1 and "1 item" or (("%d items"):format(n)),
    }
    -- QM-183: the EQUIP pile has its own token, right after the item count (it
    -- is the first section drawn), and only when it has rows -- the DE token's
    -- rule, so a bag with no set items reads exactly as before.
    if (d.counts.equip or 0) > 0 then
        out[#out + 1] = ("equip %d"):format(d.counts.equip)
    end
    out[#out + 1] = ("stay %d"):format((d.counts.keep or 0) + (d.counts.look or 0))
    -- QM-189: the VAULT pile sits beside STAY (both are "stays with the account,
    -- acted on here") and prints only when it has rows -- the DE token's rule, so
    -- a bag with no bank rows reads exactly as before.
    if (d.counts.bank or 0) > 0 then
        out[#out + 1] = ("vault %d"):format(d.counts.bank)
    end
    out[#out + 1] = mail
    out[#out + 1] = ("sell %d"):format(d.counts.auction)
    -- QM-093: the DE pile gets its own token, right beside AH, and only when it
    -- has rows (a permanent "DE 0" on every bag is noise). It is NOT added into
    -- the mail number: that one is what Fill sends, and QM-029 owns what it counts.
    if (d.counts.disenchant or 0) > 0 then
        out[#out + 1] = ("DE %d"):format(d.counts.disenchant)
    end
    out[#out + 1] = ("vendor %d"):format(d.counts.vendor)
    -- QM-256: LOOK has no token of its own any more -- it is part of STAY.
    if (d.counts.muted or 0) > 0 then
        out[#out + 1] = ("muted %d"):format(d.counts.muted)
    end
    if d.value > 0 and ns.Prices and ns.Prices.Money then
        out[#out + 1] = "~" .. ns.Prices.Money(d.value)
    end
    return table.concat(out, " " .. DOT .. " ")
end

--- Rows inside a section: by name, then bag position, so a row keeps its place
--- while its neighbours change.
local function SortRows(list)
    table.sort(list, function(a, b)
        local ae = type(a.entry) == "table" and a.entry or {}
        local be = type(b.entry) == "table" and b.entry or {}
        local an, bn = Name_of(ae):lower(), Name_of(be):lower()
        if an ~= bn then return an < bn end
        local ab, bb = tonumber(ae.bag) or 0, tonumber(be.bag) or 0
        if ab ~= bb then return ab < bb end
        return (tonumber(ae.slot) or 0) < (tonumber(be.slot) or 0)
    end)
end

--- The sections to draw, in order: Keep, Mail to <toon> (biggest pile first),
--- AH, Vendor, Look, then Muted. Only rows that pass the name filter are in
--- them; a muted verdict's rows go to Muted instead of their own section.
--- Muted rows are dimmed and still listed, never hidden.
local function BuildSections(d)
    local byKey = {}
    local function section(key, verdict, label, to)
        local s = byKey[key]
        if not s then
            s = { key = key, verdict = verdict, label = label, to = to, rows = {}, mixedAuction = 0 }
            byKey[key] = s
        end
        return s
    end
    for _, r in ipairs(d.rows) do
        local e = type(r.entry) == "table" and r.entry or {}
        if filterText == "" or Name_of(e):lower():find(filterText, 1, true) then
            local v = VerdictOf(r)
            local s
            -- QM-256: ONE route, ONE header. The AH pile on a regular toon IS
            -- the letter to the bank alt (QM-091), so it still files under that
            -- toon's header, now named by where it goes -- "Bank to X" for the
            -- bank alt, "Send to X" for any other named toon -- while the row's
            -- OWN verdict stays "auction" (so the value text, the reason,
            -- d.counts.auction, the summary's "sell n", the AH panel, Fill and
            -- /fac debug all keep reading it). A row with no destination (the
            -- bank alt itself, or no bank alt set) keeps the Bank header. Mute
            -- is still checked first.
            -- QM-093: a disenchant row follows the SAME rule -- sent to the
            -- enchanter it is one more outgoing row (merged with the other
            -- piles); with no destination (this toon IS the enchanter) it gets
            -- the DE header.
            -- QM-256: keep and look are one STAY section -- "nothing happens
            -- here" is one answer, and its reason text says which rule left it.
            local routedTo = ((v == "auction" or v == "disenchant") and DeliveryTo(r)) or nil
            if mutedVerdict[v] then
                s = section("muted", "muted", SECTION_LABEL.muted)
            elseif routedTo then
                s = section("mail:" .. routedTo, "mail", Main.DestLabel(routedTo), routedTo)
            elseif v == "mail" then
                local to = (type(r.to) == "string" and r.to ~= "") and r.to or "?"
                s = section("mail:" .. to, "mail", Main.DestLabel(to), to)
            elseif v == "keep" or v == "look" then
                s = section("stay", "keep", SECTION_LABEL.stay)
            else
                s = section(v, v, SECTION_LABEL[v])
            end
            s.rows[#s.rows + 1] = r
            if v == "auction" then s.mixedAuction = s.mixedAuction + 1 end
        end
    end
    -- QM-183: EQUIP draws FIRST -- above Stay. It is the one pile the player
    -- must never act on, so it is the row of headers he reads before anything
    -- else; `equip` never carries a destination, so it can never be routed into
    -- a mail:<toon> section (DeliveryTo refuses it).
    -- QM-189: VAULT follows Stay -- a local action like it, and it never carries
    -- a destination, so it can never be filed under a mail:<toon> header either.
    local seq = { "equip", "stay", "bank" }
    for _, to in ipairs(d.targets) do seq[#seq + 1] = "mail:" .. to end
    -- QM-093: the local Disenchant pile sits where the AH pile does -- after the
    -- outgoing mail, before Vendor (it is loot you act on here, not a sale).
    for _, key in ipairs({ "auction", "disenchant", "vendor", "muted" }) do seq[#seq + 1] = key end
    local out = {}
    for _, key in ipairs(seq) do
        local s = byKey[key]
        if s then
            SortRows(s.rows)
            out[#out + 1] = s
        end
    end
    return out
end

--- QM-088: every OPEN starts folded except LOOK -- "all headers except LOOK
--- should be collapsed on open" (the player). The keys come from the model
--- (BuildSections) and never from a list written here, so a section added later
--- is collapsed by the same rule; `look` is the one header left open, and it
--- answers expanded even on a pass where LOOK has no rows, because a fold is a
--- default and not a measure of content. Called from the draw ONCE per open
--- (OnShow latches `foldsPending`), never per build: a player who expanded KEEP
--- and closes the window gets the default back the next time it opens.
local function ResetFolds(sections)
    collapsed = {}
    for _, s in ipairs(sections or {}) do
        if s.key ~= "stay" then collapsed[s.key] = true end
    end
end

--- The draw asks this once, before it reads a single fold: it consumes the
--- latch OnShow set. One helper, so the draw keeps one upvalue for the whole
--- open-state rule (UI/Main.lua's Render sits at the client's 60-upvalue cap's
--- neighbourhood -- QM-009 round 2 refused the file once already).
local function ApplyPendingFolds(sections)
    if not foldsPending then return end
    foldsPending = false
    ResetFolds(sections)
end

-- --------------------------------------------------------------------- menu
-- Right-click a row to overrule the automatic verdict. The menu is a CHILD of
-- the window (a top-level frame survived its owner once already).

local MENU_ROW_H = 22

HideBulkMailMenu = function()
    if bulkMailMenu then bulkMailMenu:Hide() end
end

HideMenu = function()
    if menu then menu:Hide() end
    HideBulkMailMenu()
end

local function EnsureMenu()
    if menu then return menu end
    menu = CreateFrame("Frame", "FacteurMenu", frame, "BackdropTemplate")
    menu:SetSize(210, 10)
    menu:SetFrameLevel((frame:GetFrameLevel() or 1) + 30)
    menu:EnableMouse(true)

    local mbg = Solid(menu, "BACKGROUND", -6, C.panel)
    mbg:SetAllPoints(menu)
    AddBorder(menu, C.border, Pixel(menu))

    menu:Hide()
    -- No UISpecialFrames entry on purpose: CloseSpecialWindows() hides EVERY
    -- listed frame, so registering the menu (or the keep prompt, or the bulk-mail
    -- list) made one ESC close the popup AND the window with its selection. The
    -- window's own OnHide hides all of them (0.19.5).
    return menu
end

local function MenuRow(i)
    local row = menuRows[i]
    if not row then
        row = CreateFrame("Button", nil, menu)
        row:SetHeight(MENU_ROW_H)
        row:SetPoint("TOPLEFT", 4, -(i - 1) * MENU_ROW_H - 4)
        row:SetPoint("TOPRIGHT", -4, -(i - 1) * MENU_ROW_H - 4)
        row.label = Main.Px(ns.FontString(row, nil, "OVERLAY", "GameFontNormalSmall"), "body")
        row.label:SetPoint("LEFT", 6, 0)
        row.label:SetWidth(190)
        row.label:SetJustifyH("LEFT")
        row.label:SetWordWrap(false)
        ns.PaintText(row.label, C.text)
        Shadow(row.label)
        local hl = row:CreateTexture(nil, "HIGHLIGHT")
        hl:SetAllPoints(row)
        hl:SetTexture(WHITE8X8)
        ns.PaintTex(hl, C.hover)
        menuRows[i] = row
    end
    return row
end

local keepPrompt

OpenKeepPrompt = function(row)
    local entry = row.__entry
    if not entry or not entry.itemID then return end
    if not keepPrompt then
        keepPrompt = CreateFrame("Frame", "FacteurKeepPrompt", frame, "BackdropTemplate")
        keepPrompt:SetSize(236, 104)
        keepPrompt:SetFrameLevel((frame:GetFrameLevel() or 1) + 40)
        keepPrompt:EnableMouse(true)
        keepPrompt:SetBackdrop({
            bgFile = "Interface\\Tooltips\\UI-Tooltip-Background",
            edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
            tile = true, tileSize = 8, edgeSize = 12,
            insets = { left = 3, right = 3, top = 3, bottom = 3 },
        })
        keepPrompt:SetBackdropColor(0, 0, 0, 0.96)

        local label = Main.Px(ns.FontString(keepPrompt, nil, "OVERLAY", "GameFontNormalSmall"), "body")
        label:SetPoint("TOPLEFT", 10, -10)
        label:SetText("Keep how many on this character?")

        local hint = Main.Px(ns.FontString(keepPrompt, nil, "OVERLAY", "GameFontNormalSmall"), "meta")
        hint:SetPoint("TOPLEFT", 10, -26)
        hint:SetText("the rest goes to the bank alt")
        ns.PaintText(hint, C.textMuted)

        local box = CreateFrame("EditBox", "FacteurKeepCountBox", keepPrompt, "InputBoxTemplate")
        box:SetSize(70, 20)
        box:SetPoint("TOPLEFT", 10, -46)
        box:SetAutoFocus(false)
        box:SetMaxLetters(4)
        keepPrompt.box = box

        local keepBtn = CreateFrame("Button", nil, keepPrompt, "UIPanelButtonTemplate")
        keepBtn:SetSize(70, 20)
        keepBtn:SetPoint("BOTTOMRIGHT", -84, 10)
        keepBtn:SetText("Keep")
        -- QM-036: buttons carry the square rule. UIPanelButtonTemplate's own
        -- normal art is a rounded panel button; EUI's Button skin is a flat block
        -- (EllesmereUIBlizzardSkin_WindowEngine.lua WSkin.Button -> ApplyButton:
        -- the template art is faded, SetColorTexture + AddBorder replace it). Every
        -- other template button in the addon is handed over this way; these four
        -- were missed and kept the rounded corners under EUI.
        ns.Eui.Button(keepBtn)

        local autoBtn = CreateFrame("Button", nil, keepPrompt, "UIPanelButtonTemplate")
        autoBtn:SetSize(78, 20)
        autoBtn:SetPoint("BOTTOMRIGHT", -6, 10)
        autoBtn:SetText("Automatic")
        ns.Eui.Button(autoBtn)

        local function Apply()
            local target = keepPrompt.__entry
            if not target then keepPrompt:Hide() return end
            local n = tonumber(keepPrompt.box:GetText())
            if n and n > 0 then
                Judge:SetKeepCount(target.itemID, n)
                ns.Print(("keeping %d %s here - the rest goes to the bank alt")
                    :format(math.floor(n), Name_of(target)))
            else
                Judge:ClearKeepCount(target.itemID)
                ns.Print("keep amount cleared")
            end
            keepPrompt:Hide()
            HideMenu()
            Refresh()
        end

        keepBtn:SetScript("OnClick", Apply)
        autoBtn:SetScript("OnClick", function()
            local target = keepPrompt.__entry
            if target then Judge:ClearKeepCount(target.itemID) end
            keepPrompt:Hide()
            HideMenu()
            Refresh()
        end)
        box:SetScript("OnEnterPressed", Apply)
        box:SetScript("OnEscapePressed", function()
            keepPrompt:Hide()
        end)
        keepPrompt:Hide()
    end

    keepPrompt.__entry = entry
    local current = Judge:KeepCount(entry.itemID) or tonumber(entry.count) or 1
    keepPrompt.box:SetText(tostring(current))
    keepPrompt:ClearAllPoints()
    keepPrompt:SetPoint("TOPLEFT", row, "TOPRIGHT", 6, -24)
    keepPrompt:Show()
    keepPrompt.box:SetFocus()
    keepPrompt.box:HighlightText()
end

OpenMenu = function(row)
    local entry = row.__entry
    if not entry or not entry.itemID then return end
    if HideBulkMailMenu then HideBulkMailMenu() end
    local m = EnsureMenu()
    local options = {}
    local function add(label, fn) options[#options + 1] = { label = label, fn = fn } end
    local single = Name_of(entry)

    add("Keep it", function()
        if InCombat() then return end
        HideMenu()
        ns.ApplyVerdict({ entry.itemID }, "keep", nil, single)
    end)
    -- QM-189: the bank category, reachable without walking the chip cycle, and
    -- only while its switch is on -- the chip is not drawn either when it is off.
    if BankOn() then
        add("Bank it", function()
            if InCombat() then return end
            HideMenu()
            ns.ApplyVerdict({ entry.itemID }, "bank", nil, single)
        end)
    end
    add("Keep N here...", function() OpenKeepPrompt(row) end)

    -- QM-031: the "Mail to..." choices are the same candidate list the bulk
    -- menu offers -- the bank alt plus the names the player has used. With the
    -- profession boxes gone the bank alt is usually the only one.
    local bank = Alts:Bank()
    for _, name in ipairs(MailCandidates()) do
        local isBank = bank and ns.SameToon(name, bank)
        add("Mail to " .. name .. (isBank and " (bank)" or ""), function()
            if InCombat() then return end
            HideMenu()
            ns.ApplyVerdict({ entry.itemID }, "mail", name, single)
        end)
    end
    add("Leave it", function()
        if InCombat() then return end
        HideMenu()
        ns.ApplyVerdict({ entry.itemID }, "look", nil, single)
    end)
    add("Sell on the AH", function()
        if InCombat() then return end
        HideMenu()
        ns.ApplyVerdict({ entry.itemID }, "auction", nil, single)
    end)
    -- QM-093: the fifth category, reachable without the chip too. A bound item
    -- can only be disenchanted here, so the destination is nil for it.
    add("Disenchant it", function()
        if InCombat() then return end
        HideMenu()
        ns.ApplyVerdict({ entry.itemID }, "disenchant", DisenchantTarget(entry), single)
    end)
    add("Vendor it", function()
        if InCombat() then return end
        HideMenu()
        ns.ApplyVerdict({ entry.itemID }, "vendor", nil, single)
    end)

    local overrides = ns.db.overrides
    if type(overrides) == "table" and overrides[entry.itemID] then
        -- QM-200: where he set it, the consequence is visible. A `keep` call is a
        -- route veto, not a quantity, so the toon's own floor still mails the
        -- surplus above it -- and the entry that clears the call says what is
        -- left for the floor to do ("floor 20, mail 12 above it"). Only where the
        -- cap pass would really mail it: a route call, no bank alt, the bank alt
        -- itself and a soulbound row all keep the plain label it always had.
        local note = type(Judge.FloorNote) == "function" and Judge.FloorNote(entry.itemID, entry) or nil
        add("Automatic again" .. (note and (" (" .. note .. ")") or ""), function()
            if InCombat() then return end
            Judge:ClearOverride(entry.itemID)
            HideMenu()
            if Main.Refresh then Main.Refresh() end
        end)
    end

    for i, opt in ipairs(options) do
        local r = MenuRow(i)
        r.label:SetText(opt.label)
        r:SetScript("OnClick", function()
            opt.fn()
        end)
        r:Show()
    end
    for i = #options + 1, #menuRows do menuRows[i]:Hide() end

    local menuH = #options * MENU_ROW_H + 8
    m:SetSize(210, menuH)
    m:ClearAllPoints()
    -- Keep the menu out of the tooltip column. Choose the side with enough
    -- measured space to contain the whole popup inside the window.
    local gap = 4
    local roomAbove, roomBelow
    if row.GetTop and row.GetBottom and frame.GetTop and frame.GetBottom then
        local rowTop, rowBottom = row:GetTop(), row:GetBottom()
        local winTop, winBottom = frame:GetTop(), frame:GetBottom()
        if rowTop and rowBottom and winTop and winBottom then
            roomAbove = winTop - rowTop - gap
            roomBelow = rowBottom - winBottom - gap
        end
    end
    local fitsAbove = roomAbove and roomAbove >= menuH
    local fitsBelow = roomBelow and roomBelow >= menuH
    if fitsBelow then
        m:SetPoint("TOPLEFT", row, "BOTTOMLEFT", 0, -gap)
    else
        -- A Facteur ITEMS window is taller than the complete action list plus a
        -- row, so if below does not fit the measured upper side must fit.
        m:SetPoint("BOTTOMLEFT", row, "TOPLEFT", 0, gap)
    end
    m:Show()
end

--- Selection visual on one pooled row (1px accent border + lighter background).
local function PaintRowSelection(row, isSel)
    if row.selBg then
        if isSel then row.selBg:Show() else row.selBg:Hide() end
    end
    if row.selBorder then
        for _, edge in ipairs(row.selBorder) do
            if isSel then edge:Show() else edge:Hide() end
        end
    end
end

local function SelectedCount()
    local n = 0
    for _ in pairs(selected) do n = n + 1 end
    return n
end

local function SelectedIDs()
    local out, seen = {}, {}
    if data and type(data.rows) == "table" then
        for _, r in ipairs(data.rows) do
            local id = type(r.entry) == "table" and r.entry.itemID
            if id and selected[id] and not seen[id] then
                seen[id] = true
                out[#out + 1] = id
            end
        end
    end
    local extra = {}
    for id in pairs(selected) do
        if not seen[id] then extra[#extra + 1] = id end
    end
    table.sort(extra)
    for _, id in ipairs(extra) do out[#out + 1] = id end
    return out
end

function Main.SelectedIDs() return SelectedIDs() end
function Main.IsSelected(itemID) return selected[itemID] == true end
--- What the last drag did, or why it did nothing ("none" until one has ended).
function Main.DropInfo() return lastDrop end
function Main.ClearSelection()
    selected = {}
    lastClickedID, lastClickedRowIdx = nil, nil
    if SyncSelectionUI then SyncSelectionUI() end
end

--- QM-098: where everything that sits ABOVE the footer starts, measured up from
--- the window's bottom edge. It was FOOT_H plus the LOW STOCK strip's height;
--- QM-199 retired the strip with the floor model it reported, so the band is the
--- footer again. The ONE function stays: the hint line, the list, the bulk bar
--- and every build-time anchor ask it, so they cannot disagree.
function Main.Lift()
    return FOOT_H
end

local function ApplyBottomAnchors(bulkShown)
    if not (frame and scroll and hintFS) then return end
    local extra = bulkShown and BULK_H or 0
    local lift = Main.Lift()
    hintFS:ClearAllPoints()
    hintFS:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", 16, lift + extra + 9)
    hintFS:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -16, lift + extra + 9)
    scroll:ClearAllPoints()
    scroll:SetPoint("TOPLEFT", frame, "TOPLEFT", 8, -LIST_TOP)
    scroll:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -20, lift + extra + 26)
    if scroll.UpdateScrollChildRect then scroll:UpdateScrollChildRect() end
    if scroll.GetVerticalScrollRange then
        local range = tonumber(scroll:GetVerticalScrollRange()) or 0
        if (tonumber(scroll:GetVerticalScroll()) or 0) > range then
            scroll:SetVerticalScroll(range)
        end
    end
end

--- QM-098: the bulk bar's two anchors, from Main.Lift() -- build time and after
--- any layout move, so the bar and the list below it can never disagree about
--- how tall the footer band is.
function Main.AnchorBulk()
    if not (frame and bulkBar) then return end
    local px = Pixel(frame)
    bulkBar:ClearAllPoints()
    bulkBar:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", px, Main.Lift())
    bulkBar:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -px, Main.Lift())
end

local function SyncBulkButtons()
    if not bulkBar then return end
    local inCombat = InCombat()
    local hasMailTarget = #MailCandidates() > 0
    for _, b in ipairs(bulkButtons) do
        if b == bulkMailBtn then
            local ok = (not inCombat) and hasMailTarget
            if b.SetEnabled then b:SetEnabled(ok) end
            b:SetAlpha(ok and 1 or 0.45)
            local col = ok and C.text or C.textMuted
            ns.PaintText(b.label, col)
            if inCombat then
                b.__disabledReason = "Disabled in combat"
            elseif not hasMailTarget then
                b.__disabledReason = "No mail target configured in Who is who (/fs)"
            else
                b.__disabledReason = nil
            end
        else
            local ok = not inCombat
            if b.SetEnabled then b:SetEnabled(ok) end
            b:SetAlpha(ok and 1 or 0.45)
            local col = ok and C.text or C.textMuted
            ns.PaintText(b.label, col)
            b.__disabledReason = inCombat and "Disabled in combat" or nil
        end
    end
end

local function SyncCombatState()
    local inCombat = InCombat()
    for _, r in ipairs(rowPool) do
        if r.chip then
            if r.chip.SetEnabled then r.chip:SetEnabled(not inCombat) end
            r.chip:SetAlpha(inCombat and 0.45 or 1)
        end
    end
    SyncBulkButtons()
end

UpdateBulkBar = function()
    if not bulkBar then return end
    local n = SelectedCount()
    local show = n >= 1
    if bulkLabel then
        bulkLabel:SetText(("%d selected ->"):format(n))
    end
    local wasShown = bulkBar:IsShown() and true or false
    if show then
        bulkBar:Show()
    else
        bulkBar:Hide()
        HideBulkMailMenu()
    end
    SyncBulkButtons()
    if wasShown ~= show then
        ApplyBottomAnchors(show)
    end
    if layout then layout.selected = n end
end

SyncSelectionUI = function()
    for _, w in ipairs(rowPool) do
        if w:IsShown() then
            local e = w.__entry
            local id = type(e) == "table" and e.itemID
            PaintRowSelection(w, id ~= nil and selected[id] == true)
        end
    end
    UpdateBulkBar()
end

ClickRow = function(row)
    local e = row and row.__entry
    if type(e) ~= "table" or not e.itemID then return end
    if filterBox and filterBox.HasFocus and filterBox:HasFocus() then
        filterBox:ClearFocus()
    end
    local id = e.itemID
    local shift, ctrl = ShiftDown(), CtrlDown()

    local targetIdx = row.__rowIdx
    if not (targetIdx and visibleRows[targetIdx] and visibleRows[targetIdx].itemID == id) then
        targetIdx = nil
        for idx, vr in ipairs(visibleRows) do
            if vr.widget == row or (not targetIdx and vr.itemID == id) then
                targetIdx = idx
                if vr.widget == row then break end
            end
        end
    end

    if shift then
        local anchorIdx
        if lastClickedRowIdx and visibleRows[lastClickedRowIdx]
            and visibleRows[lastClickedRowIdx].itemID == lastClickedID then
            anchorIdx = lastClickedRowIdx
        elseif lastClickedID then
            for idx, vr in ipairs(visibleRows) do
                if vr.itemID == lastClickedID then anchorIdx = idx break end
            end
        end
        if anchorIdx and targetIdx then
            local lo, hi = math.min(anchorIdx, targetIdx), math.max(anchorIdx, targetIdx)
            for idx = lo, hi do
                local vr = visibleRows[idx]
                -- Dimmed (muted) rows are left out of a range, unless they are
                -- one of its two ends: you did not point at them.
                if vr and vr.itemID and (not vr.isMuted or idx == anchorIdx or idx == targetIdx) then
                    selected[vr.itemID] = true
                end
            end
        else
            selected[id] = true
        end
    elseif ctrl then
        if selected[id] then selected[id] = nil else selected[id] = true end
    else
        selected = { [id] = true }
    end
    lastClickedID = id
    lastClickedRowIdx = targetIdx
    SyncSelectionUI()
end

SelectSection = function(rows)
    if type(rows) ~= "table" then return end
    local firstID, lastID
    selected = {}
    for _, r in ipairs(rows) do
        local id = type(r) == "table" and type(r.entry) == "table" and r.entry.itemID
        if id then
            selected[id] = true
            if not firstID then firstID = id end
            lastID = id
        end
    end
    lastClickedID = lastID or firstID
    lastClickedRowIdx = nil
    SyncSelectionUI()
end

SelectAllVisible = function()
    selected = {}
    local lastID, lastIdx
    for idx, vr in ipairs(visibleRows) do
        if not vr.isMuted and vr.itemID then
            selected[vr.itemID] = true
            lastID = vr.itemID
            lastIdx = idx
        end
    end
    lastClickedID = lastID
    lastClickedRowIdx = lastIdx
    SyncSelectionUI()
end

local function OpenBulkMailMenu()
    if InCombat() then return end
    local cands = MailCandidates()
    if #cands == 0 then return end
    if menu then menu:Hide() end
    if not bulkMailMenu then
        bulkMailMenu = CreateFrame("Frame", "FacteurBulkMailMenu", frame, "BackdropTemplate")
        bulkMailMenu:SetSize(180, 10)
        bulkMailMenu:SetFrameLevel((frame:GetFrameLevel() or 1) + 35)
        bulkMailMenu:EnableMouse(true)
        local bg = Solid(bulkMailMenu, "BACKGROUND", -6, C.panel)
        bg:SetAllPoints(bulkMailMenu)
        AddBorder(bulkMailMenu, C.border, Pixel(bulkMailMenu))
        bulkMailMenu:Hide()
    end
    local bank = Alts and Alts:Bank()
    for i, name in ipairs(cands) do
        local r = bulkMailRows[i]
        if not r then
            r = CreateFrame("Button", nil, bulkMailMenu)
            r:SetHeight(MENU_ROW_H)
            r:SetPoint("TOPLEFT", 4, -(i - 1) * MENU_ROW_H - 4)
            r:SetPoint("TOPRIGHT", -4, -(i - 1) * MENU_ROW_H - 4)
            r.label = Main.Px(ns.FontString(r, nil, "OVERLAY", "GameFontNormalSmall"), "body")
            r.label:SetPoint("LEFT", 6, 0)
            r.label:SetWidth(160)
            r.label:SetJustifyH("LEFT")
            r.label:SetWordWrap(false)
            ns.PaintText(r.label, C.text)
            Shadow(r.label)
            local hl = r:CreateTexture(nil, "HIGHLIGHT")
            hl:SetAllPoints(r)
            hl:SetTexture(WHITE8X8)
            ns.PaintTex(hl, C.hover)
            bulkMailRows[i] = r
        end
        local isBank = bank and ns.SameToon(name, bank)
        r.__target = name
        r.label:SetText(isBank and (name .. " (bank)") or name)
        r:SetScript("OnClick", function(self)
            local target = self.__target
            HideMenu()
            if not InCombat() and target then
                ns.ApplyVerdict(SelectedIDs(), "mail", target)
            end
        end)
        r:Show()
    end
    for i = #cands + 1, #bulkMailRows do bulkMailRows[i]:Hide() end
    bulkMailMenu:SetSize(180, #cands * MENU_ROW_H + 8)
    bulkMailMenu:ClearAllPoints()
    bulkMailMenu:SetPoint("BOTTOMLEFT", bulkMailBtn, "TOPLEFT", 0, 2)
    bulkMailMenu:Show()
end

-- ---------------------------------------------------------------------- drag

local function EnsureGhost()
    if ghost then return ghost end
    ghost = CreateFrame("Frame", nil, UIParent)
    ghost:SetSize(180, 22)
    ghost:SetFrameStrata("TOOLTIP")
    if ghost.EnableMouse then ghost:EnableMouse(false) end
    local bg = Solid(ghost, "BACKGROUND", -5, C.panel)
    bg:SetAllPoints(ghost)
    AddBorder(ghost, C.accent, Pixel(ghost))
    ghost.label = Main.Px(ns.FontString(ghost, nil, "OVERLAY", "GameFontNormalSmall"), "body")
    ghost.label:SetPoint("LEFT", ghost, "LEFT", 8, 0)
    ghost.label:SetPoint("RIGHT", ghost, "RIGHT", -8, 0)
    ghost.label:SetJustifyH("LEFT")
    ghost.label:SetWordWrap(false)
    ns.PaintText(ghost.label, C.text)
    Shadow(ghost.label)
    ghost:Hide()
    return ghost
end
Main.DragGhost = function() return ghost end

local function PositionGhost()
    if not ghost then return end
    local cx, cy = CursorPos(UIParent)
    ghost:ClearAllPoints()
    ghost:SetPoint("LEFT", UIParent, "BOTTOMLEFT", cx + 12, cy)
end

CancelDrag = function(why)
    local was = dragActive
    dragActive = false
    pendingDrag = nil
    pressDown = nil
    dragRow = nil
    -- QM-226: a cancelled collapse drag must not leave the mark glued to the
    -- cursor -- the client's own StartMoving is stopped, the same call the drop
    -- uses (it is a no-op on a mark that never moved).
    if collapseDragging and Main.collapseButton
        and type(Main.collapseButton.StopMovingOrSizing) == "function" then
        pcall(Main.collapseButton.StopMovingOrSizing, Main.collapseButton)
    end
    collapseDragging = false
    if dragWatcher then dragWatcher:Hide() end
    if ghost then
        ghost:SetScript("OnUpdate", nil)
        ghost:Hide()
    end
    if was and why then lastDrop = why end
end

--- True once the engine says the left button is up. A stub or a client without
--- the call answers "not known", which is never "released".
local function LeftReleased()
    local fn = rawget(_G, "IsMouseButtonDown")
    if type(fn) ~= "function" then return false end
    local ok, down = pcall(fn, "LeftButton")
    return ok and down == false
end

BeginDrag = function(row)
    if InCombat() then CancelDrag() return end
    local e = row and row.__entry
    if type(e) ~= "table" or not e.itemID then CancelDrag() return end
    if HideMenu then HideMenu() end
    -- A drag from a row outside the selection selects that row first; from a
    -- row inside it, the whole selection travels.
    if not selected[e.itemID] then
        selected = { [e.itemID] = true }
        lastClickedID = e.itemID
        lastClickedRowIdx = row.__rowIdx
        SyncSelectionUI()
    end
    local n = SelectedCount()
    if n == 0 then CancelDrag() return end
    local g = EnsureGhost()
    g.label:SetText(n == 1 and Truncate(Name_of(e), 22) or ("Move " .. n .. " items"))
    dragActive = true
    dragRow = row
    pendingDrag = nil
    if dragWatcher then dragWatcher:Hide() end
    PositionGhost()
    g:Show()
    g:SetScript("OnUpdate", function()
        if not dragActive then return end
        if InCombat() then CancelDrag("cancelled: combat") return end
        if not frame or not frame:IsShown() then CancelDrag("cancelled: window closed") return end
        -- Leaving the window ends the drag for good: coming back in does not
        -- revive it, and a release out there can never fire a move.
        if not CursorInWindow() then CancelDrag("cancelled: cursor left the window") return end
        -- Backstop: a row that was re-laid out mid-drag (a bag refresh) can lose
        -- its OnDragStop, so settle the drop from the button state too.
        if LeftReleased() then FinishDrag(dragRow) return end
        PositionGhost()
    end)
end

--- A frame's name for the debug line, or what kind of thing it is.
local function FocusName(f)
    if type(f) ~= "table" then return "nothing" end
    local ok, name = pcall(function() return f.GetName and f:GetName() end)
    if ok and type(name) == "string" and name ~= "" then return name end
    local named = rawget(f, "__name")
    if type(named) == "string" and named ~= "" then return named end
    local okT, kind = pcall(function() return f.GetObjectType and f:GetObjectType() end)
    if okT and type(kind) == "string" then return kind end
    return "a frame"
end

--- What is under the cursor, walking up from the top frame: a section header
--- gives (verdict, to); a bulk-bar button gives its verdict (the Mail button
--- gives isMail instead: it needs a toon). Anything else gives nothing.
local function ResolveDropTarget()
    local top
    for _, f in ipairs(MouseFoci()) do
        if f ~= ghost then top = f break end
    end
    if type(top) ~= "table" then return nil, nil, false, "nothing" end
    local cand = top
    for _ = 1, 3 do
        if type(cand) ~= "table" then break end
        if cand.__isSectionHeader then
            if cand.__verdict and cand.__verdict ~= "muted" then
                return cand.__verdict, cand.__to, false, "header " .. tostring(cand.__key)
            end
            return nil, nil, false, "the Muted header"
        end
        if cand.__isBulkButton and cand.__verdict then
            local label = "bulk button " .. tostring(cand.__verdict)
            if cand.__verdict == "mail" then return nil, nil, true, label end
            return cand.__verdict, nil, false, label
        end
        cand = (cand.GetParent and cand:GetParent()) or rawget(cand, "__parent")
    end
    return nil, nil, false, FocusName(top)
end

--- The mouse went up. Settles whatever the press was: a drop (apply the verdict
--- to the whole selection), a cancelled drag (nothing happens, selection kept),
--- or a "drag" that never reached 4px, which is just a click.
FinishDrag = function()
    -- QM-226: the collapse mark settles its own drop (a saved spot, no verdict,
    -- no window move). A mark press that never reached 4 px is left to the
    -- button's own OnClick: one restore path, never two.
    if collapseDragging then return Main.FinishCollapseDrag(Main.collapseButton) end
    if pendingDrag and not dragActive then
        local r = pendingDrag
        if r and r.__isCollapseMark then CancelDrag() return end
        CancelDrag()
        suppressClick = true
        ClickRow(r)
        return
    end
    if not dragActive then CancelDrag() return end
    suppressClick = true
    local inside = CursorInWindow()
    CancelDrag()
    if not inside then lastDrop = "cancelled: released outside the window" return end
    if InCombat() then lastDrop = "cancelled: combat" return end
    local verdict, to, isMail, where = ResolveDropTarget()
    if isMail then
        -- The Mail button needs a toon: one candidate is the answer, several
        -- open the same dropdown the click would, and the selection stays.
        local cands = MailCandidates()
        if #cands == 0 then
            lastDrop = "no target: no mail toon configured"
            ns.Print("No mail toon is set - name one in Who is who (/fs).")
            return
        end
        if #cands > 1 then
            lastDrop = "pick a toon for the mail"
            OpenBulkMailMenu()
            return
        end
        verdict, to = "mail", cands[1]
    end
    if not verdict then lastDrop = "no target: cursor over " .. tostring(where) return end
    if verdict == "mail" then
        local me = ns.PlayerName and ns.PlayerName() or ""
        if type(to) ~= "string" or to == "" or to == "?" or ns.SameToon(to, me) then
            lastDrop = "refused: no valid mail toon (" .. tostring(to) .. ")"
            ns.Print("That group has no toon to mail to - name one in Who is who (/fs).")
            return
        end
    end
    local n = ns.ApplyVerdict(SelectedIDs(), verdict, to)
    lastDrop = ("%d moved -> %s%s via %s"):format(n, verdict, to and (" " .. to) or "", where)
end

-- ------------------------------------------ QM-018: an item dropped from bags
-- The player picks an item up in the INVENTORY and lets it go over a section
-- header: that item gets this section's verdict, through the same
-- ns.ApplyVerdict the chips and the row drag use. The bags are read-only here:
-- we read what the cursor holds and hand the item back to its own slot
-- (ClearCursor), we never Pickup / split / re-stack it.
--
-- The stock pattern on this client (flavor forever): a frame script named
-- OnReceiveDrag (16001's own XML wires it: Blizzard_ArtifactUI, AuctionHouse,
-- AzeriteRespecUI...) whose handler reads C_Cursor.GetCursorItem() and calls
-- ClearCursor(). There is NO bare GetCursorItem() global on 16001
-- (wow_api_search: only C_Cursor.GetCursorItem(), returning an ItemLocation),
-- so the item id is read with GetCursorInfo() -- which the client's own
-- Blizzard_ArtifactUI/Blizzard_ArtifactPerks.lua:762 reads as
-- "type, itemID, itemLink" -- with the ItemLocation path kept as a fallback.

--- QM-018's session state (a table, so the file keeps its chunk-local budget).
Main.Drop = { warnedCombat = false, warnedTarget = false, armed = false, seen = nil }

--- What the cursor holds: the itemID, else nil plus what it was instead
--- ("none", "spell", "money", ...). Read-only; never moves anything.
function Main.CursorItemID()
    local info = rawget(_G, "GetCursorInfo")
    if type(info) == "function" then
        local ok, kind, itemID = pcall(info)
        if ok then
            if kind == nil then return nil, "none" end
            if kind ~= "item" then return nil, tostring(kind) end
            return tonumber(itemID), "item"
        end
    end
    -- Fallback: C_Cursor.GetCursorItem() -> ItemLocation -> its bag and slot.
    local cursor = rawget(_G, "C_Cursor")
    local get = type(cursor) == "table" and rawget(cursor, "GetCursorItem")
    if type(get) ~= "function" then return nil, "?"
    end
    local okLoc, loc = pcall(get)
    if not okLoc or type(loc) ~= "table" then return nil, "none" end
    local container = rawget(_G, "C_Container")
    if type(loc.GetBagAndSlot) ~= "function" or type(container) ~= "table"
        or type(rawget(container, "GetContainerItemID")) ~= "function" then
        return nil, "item"
    end
    local okSlot, bag, slot = pcall(loc.GetBagAndSlot, loc)
    if not okSlot or bag == nil or slot == nil then return nil, "item" end
    local okID, id = pcall(container.GetContainerItemID, bag, slot)
    return okID and tonumber(id) or nil, "item"
end

--- The item's name, for the one chat line ApplyVerdict prints.
function Main.ItemName(id)
    -- 16001 keeps the item cache behind C_Item (wow_api_diff: bare GetItemInfo
    -- is NOT AVAILABLE), so the legacy global is only the fallback.
    local name = ns.Call({ "C_Item.GetItemInfo", "GetItemInfo" }, id)
    if type(name) == "string" and name ~= "" then return name end
    return nil
end

--- Hand the cursor item back to the slot it came from. This is the call
--- Blizzard's own OnReceiveDrag handlers make (AzeriteRespecItemSlotMixin:164):
--- ClearCursor returns a bag item to its own slot -- it never moves, re-stacks
--- or destroys it. A drop we refuse must not leave the item stuck on the cursor.
function Main.ReleaseCursor()
    local fn = rawget(_G, "ClearCursor")
    if type(fn) == "function" then pcall(fn) end
end

--- The verdict a drop on this header writes, or nil when it is not a drop
--- target. The Muted section is display state, not a destination (Judge has no
--- "muted" verdict), and a Mail header with no real toon cannot be written.
function Main.DropVerdict(h)
    if type(h) ~= "table" then return nil end
    local v, to = h.__verdict, h.__to
    if v == nil or v == "muted" then return nil end
    if v == "mail" then
        if type(to) ~= "string" or to == "" or to == "?" then return nil end
        local me = ns.PlayerName and ns.PlayerName() or ""
        if ns.SameToon(to, me) then return nil end
        return "mail", to
    end
    if not DEST_WORD[v] then return nil end     -- only what SetOverride accepts
    return v
end

--- The section header under the cursor, walking up from the top frame. Only
--- the poll backstop below needs it: OnReceiveDrag hands its own frame in.
local function HeaderUnderCursor()
    for _, f in ipairs(MouseFoci()) do
        local cand = f
        for _ = 1, 3 do
            if type(cand) ~= "table" then break end
            if cand.__isSectionHeader then return cand end
            cand = (cand.GetParent and cand:GetParent()) or rawget(cand, "__parent")
        end
    end
end

--- Classify the item on the cursor per `h`'s section, then redraw. Called from
--- the header's OnReceiveDrag (and from the cursor poll when the drop script
--- did not fire; `knownID` is the id the poll saw before the cursor emptied).
--- Returns true when an override was written.
function Main.HeaderDrop(h, via, knownID)
    local id, kind = tonumber(knownID), "item"
    if not id then id, kind = Main.CursorItemID() end
    local key = type(h) == "table" and tostring(h.__key) or "?"
    Main.Drop.armed = false        -- this drop is handled: no poll backstop
    if not id then
        lastDrop = "no item on the cursor (" .. tostring(kind) .. ") over header " .. key
        return false
    end
    Main.ReleaseCursor()
    if InCombat() then
        lastDrop = "ignored: combat (" .. key .. ")"
        if not Main.Drop.warnedCombat then
            Main.Drop.warnedCombat = true
            ns.Print("Not while you're in combat - drop it again after the fight.")
        end
        return false
    end
    local verdict, to = Main.DropVerdict(h)
    if not verdict then
        lastDrop = "no target: header " .. key
        if not Main.Drop.warnedTarget then
            Main.Drop.warnedTarget = true
            ns.Print("That section can't take a drop - Stay, Bank, Vault, Vendor and DE can.")
        end
        return false
    end
    local name = Main.ItemName(id) or ("item " .. id)
    local n = ns.ApplyVerdict({ id }, verdict, to, Main.ItemName(id))
    lastDrop = ("%s -> %s%s via header %s%s"):format(name, verdict,
        to and (" " .. to) or "", key, via and (" (" .. via .. ")") or "")
    return n > 0
end

--- Light every header that can take the cursor item, and only those. Called by
--- the poll watcher and at the end of Render (the headers are pooled, so a
--- redraw would otherwise keep a stale outline).
function Main.SyncDropTargets()
    local id = Main.CursorItemID()
    local able = id ~= nil and not InCombat()
    for i = 1, #headerPool do
        local h = headerPool[i]
        if h and ns.Skin and ns.Skin.DropTarget then
            ns.Skin.DropTarget(h, able and Main.DropVerdict(h) ~= nil)
        end
    end
    return able
end

--- QM-018: the cursor poll. 16001 has no CURSOR_UPDATE event (wow_api_event_
--- search: only WORLD_CURSOR_TOOLTIP_UPDATE), so a ~10 Hz OnUpdate asks what the
--- cursor holds and repaints only when that answer changes. It also backstops
--- the drop: an item that leaves the cursor without a HeaderDrop call is
--- resolved from the frames under the mouse, so a client that does not deliver
--- OnReceiveDrag to a plain Button still classifies.
function Main.BuildDropTargets()
    if cursorWatch then return cursorWatch end
    cursorWatch = CreateFrame("Frame", nil, frame)
    cursorWatch:SetSize(1, 1)
    cursorWatch:SetPoint("TOPLEFT", frame, "TOPLEFT", 0, 0)
    local state = { at = 0 }
    cursorWatch:SetScript("OnUpdate", function(_, elapsed)
        state.at = state.at + (tonumber(elapsed) or 0)
        if state.at < DROP_POLL then return end
        state.at = 0
        local id = Main.CursorItemID()
        local seen = Main.Drop.seen
        if id and not seen then
            Main.Drop.armed = true
        elseif seen and not id then
            if Main.Drop.armed then
                Main.Drop.armed = false
                local h = HeaderUnderCursor()
                if h then Main.HeaderDrop(h, "poll", seen) end
            end
        end
        Main.Drop.seen = id
        if id ~= seen then Main.SyncDropTargets() end
    end)
    return cursorWatch
end

--- The cursor poll frame (the suite drives its OnUpdate by hand).
Main.DropWatch = function() return cursorWatch end

--- What /fac debug prints as curs=…: the drop is invisible in game unless the
--- debug line says whether the client saw an item on the cursor at all.
function Main.CursorInfo()
    local id, kind = Main.CursorItemID()
    if not id then return tostring(kind or "none") end
    return ("item %d %s"):format(id, Main.ItemName(id) or "?")
end

--- One section header, from a section record.
local function PaintHeader(h, s)
    h.__key = s.key
    h.__verdict = s.verdict
    h.__to = s.to
    h.__rows = s.rows
    -- QM-017: the chevron turns (open = down, folded = right); the text caret is
    -- only the fallback when the skin layer is missing.
    if h.caret.SetOpen then
        h.caret:SetOpen(not collapsed[s.key])
    else
        h.caret:SetText(collapsed[s.key] and ">" or "v")
    end
    if s.verdict == "muted" then
        h.chip.label:SetText("|c" .. COLOR.look .. "MUTED|r")
        ns.PaintTex(h.chip.bg, { 1, 1, 1, 0.06 })
    else
        PaintChip(h.chip, s.verdict)
    end
    h.label:SetText(s.label)
    h.count:SetText(("(%d)"):format(#s.rows))
end

--- One pooled row, from a verdict row. A muted row is dimmed, never hidden.
local function FillRow(widget, r, isMuted)
    local e = type(r.entry) == "table" and r.entry or {}
    local v = VerdictOf(r)
    local g = type(r.group) == "table" and r.group or nil
    -- QM-017: a grouped row carries the summed stack count; an ungrouped one
    -- still reads its own entry.count.
    local count = (g and tonumber(g.total)) or tonumber(e.count) or 1
    widget.__entry = e
    widget.__itemID = e.itemID
    widget.__group = g
    widget.__reason = r.reason
    widget.__verdict = v
    widget.__to = r.to
    widget:SetAlpha(isMuted and 0.45 or 1)

    local icon = e.icon
    if type(icon) == "string" and icon ~= "" then
        widget.icon:SetTexture(icon)
    else
        widget.icon:SetTexture(tonumber(icon) or FALLBACK_ICON)
    end
    -- entry.quality is GetItemInfo's 3rd return, already read by Scan. (Not the
    -- 9th: that one is the equip slot.) No extra item-info call per row.
    local q = QUALITY_RGB[tonumber(e.quality) or -1]
    if q then
        widget.iconBorder:SetVertexColor(q[1], q[2], q[3], 1)
    else
        widget.iconBorder:SetVertexColor(1, 1, 1, 0.18)
    end

    -- QM-095: each string is fitted to the box it draws in, measured in its own
    -- face; Truncate's character caps stay as the outer bound. The " xN" suffix
    -- is measured on its own so the ellipsis never lands under the count.
    local name = Truncate(Name_of(e), 38)
    local suffix = (count > 1) and (" x" .. count) or ""
    local suffixW = TextWidth(widget.label, suffix) or 0
    widget.label:SetText(Fit(widget.label, name, L.label - suffixW)
        .. ((suffix ~= "") and (" |cffa2a5a9x" .. count .. "|r") or ""))
    widget.reason:SetText(Fit(widget.reason, Truncate(tostring(r.reason or ""), 36), REASON_W))
    -- QM-012: the destination hint, if the last scan produced one. Never part
    -- of the verdict -- the row is drawn exactly as before when there is none.
    -- QM-016: a disenchant number the route could not use says so here.
    local hint = type(r.stockHint) == "string" and r.stockHint
        or (type(r.deHint) == "string" and r.deHint or "")
    -- QM-199: the account-wide floor's row hint ("everyone needs 20 . short:
    -- A, B") is retired with the floor. What is left is the scan's own hint
    -- (`stockHint` / `deHint`, read above) and the group tail below.

    -- QM-017: a grouped row says how its total was built ("240 total in 6
    -- stacks"), after any hint the scan produced.
    if g and (tonumber(g.stacks) or 0) > 1 then
        local gt = ("%d total in %d stacks"):format(count, g.stacks)
        hint = hint ~= "" and (hint .. " " .. DOT .. " " .. gt) or gt
    end
    -- QM-095: the COMPLETE hint is fitted once, at the end. The old
    -- Truncate(hint, 46) put its "..." before the group tail was appended, in
    -- the middle of the line.
    hint = Fit(widget.hint, hint, L.label)
    widget.__hint = hint ~= "" and hint or nil
    if hint ~= "" then
        widget.hint:SetText(hint)
        widget.hint:Show()
    else
        widget.hint:SetText("")
        widget.hint:Hide()
    end
    -- QM-256: EQUIP and conjured rows are FLOORS, not routes -- they carry no
    -- chip at all (the row's reason says why). The pool is reused, so the chip is
    -- shown again for every row that does carry a route.
    local conjured = type(ns.Judge) == "table" and ns.Judge.CONJURED_KEEP_WHY or nil
    if v == "equip" or (conjured ~= nil and r.reason == conjured) then
        widget.chip:Hide()
    else
        widget.chip:Show()
        PaintChip(widget.chip, v)
    end
    PaintRowSelection(widget, e.itemID ~= nil and selected[e.itemID] == true)
    -- The chip's combat state is SyncCombatState()'s job: it runs once per Render
    -- over every pooled row, including rows this pass did not draw. Doing it again
    -- per row cost a pcall + two widget calls on every keystroke in the filter box
    -- (0.19.5).
end

--- QM-052: the refresh instrument. A *manual* pass (the REFRESH button and
--- /fac rescan) prints one chat line so a stale verdict can be told apart from
--- a stale paint in game:
---   refresh: rows=N changed=M [repainted=K]
--- M counts judged rows whose verdict/reason/to moved since the previous pass
--- (changed=0 on an unchanged world is correct -- no hint is printed then).
--- K counts drawn rows whose chip or reason text moved on the same pass, and
--- is only printed when the data moved: changed>0 with repainted=0 is the
--- pooled-row paint bug. Automatic passes (OnShow, BAG_UPDATE, a chip click,
--- /fac test) print nothing.
local lastPass                      -- [row key] = "verdict|reason|to", previous pass
local painted                       -- [draw index] = "chip|reason", previous draw

--- Stable identity of one judged row across passes: the bag stack it came from.
--- A floor row (QM-021) is one of several rows built from the same stack, so
--- its recipient rank is part of the key.
local function RowKey(row, i)
    local e = type(row) == "table" and type(row.entry) == "table" and row.entry or nil
    if not e or e.itemID == nil then return "row" .. i end
    return tostring(e.itemID) .. "@" .. tostring(e.bag) .. ":" .. tostring(e.slot)
        .. "#" .. tostring(row.fillRank or "")
end

--- What one row DECIDED: the three fields a player reads as the verdict.
local function RowSig(row)
    if type(row) ~= "table" then return tostring(row) end
    return tostring(row.verdict) .. "|" .. tostring(row.reason) .. "|" .. tostring(row.to)
end

--- QM-061: the live UI scale (1 when UI/Skin.lua is out of the picture -- the
--- window still has to build), and a size stated in PHYSICAL pixels as the
--- UI-unit number SetFont wants. Both hang off Main rather than becoming chunk
--- locals: this file's chunk is at the 200-locals edge (check.js).
function Main.Scale()
    local skin = ns.Skin
    if type(skin) == "table" and type(skin.Scale) == "function" then
        local ok, n = pcall(skin.Scale)
        n = ok and tonumber(n) or nil
        if n and n > 0 then return n end
    end
    return 1
end

function Main.PhysPx(n)
    return (tonumber(n) or 0) / Main.Scale()
end

--- QM-095: the two text lines are the row's CONTENT. `ROW_H` is a floor, not the
--- height: at uiScale 0.5 the label's line box (16) plus the gap (1) plus the
--- hint's (14) is 31 UI units of text that a 30-unit row cannot hold, and at 0.64
--- the hint's box hung 3.5 units BELOW the row's bottom -- under the selection
--- wash and through its 1px border. Nothing grows at 0.64 / 0.75 / 1.0, where the
--- block already fits. Returns height, labelBox, gap, hintBox, topPad.
function Main.RowBox()
    local skin = ns.Skin
    local px = type(skin) == "table" and type(skin.PX) == "table" and skin.PX or nil
    local labelPx = tonumber(px and px.body) or 8
    local metaPx = tonumber(px and px.meta) or 7
    local label = math.ceil(Main.PhysPx(labelPx))
    local hint = math.ceil(Main.PhysPx(metaPx))
    local gap = 1
    local pad = Main.PhysPx(1)              -- one PHYSICAL pixel of air, top and bottom
    local mine = label + gap + hint + pad * 2
    local h = (mine > ROW_H) and mine or ROW_H
    return h, label, gap, hint, (h - label - gap - hint) / 2
end

--- QM-061: size ONE string from the skin's physical-pixel role table (Skin.PX:
--- title / header / body / meta). Returns the string, so a creation site stays
--- one line. A no-op without UI/Skin.lua.
function Main.Px(fs, role)
    local skin = ns.Skin
    if type(skin) ~= "table" or type(skin.TextPx) ~= "function" then return fs end
    local px = type(skin.PX) == "table" and tonumber(skin.PX[role]) or nil
    return skin.TextPx(fs, px or 8)
end

--- QM-070: one text rule per band. Every label in the footer band is built
--- HERE, so the CTA and its ghost can differ in fill, ink and letterspacing and
--- in nothing else: same face, same physical size, same flags. The rule exists
--- because the CTA used to get EUI's OUTLINE flag while the ghost beside it
--- stayed plain -- 10 px of ink next to 8 px at the same stated size -- and two
--- rounds of "fix the box" only made that difference more obvious.
---   `width` is the label's width in UI units; `px` is the band's physical
---   size (default: Skin.PX.body). Callers add only their own letterspacing.
function Main.FooterLabel(button, width, px)
    local fs = ns.FontString(button, nil, "OVERLAY", "GameFontNormalSmall")
    button.label = fs
    Main.Px(fs, "body")                     -- the band's size role, on the string's own flags
    fs:SetPoint("CENTER", button, "CENTER", 0, 0)
    fs:SetWidth(width)
    fs:SetJustifyH("CENTER")
    fs:SetJustifyV("MIDDLE")
    fs:SetWordWrap(false)
    Shadow(fs)
    -- Skin.TextPx records the band's PHYSICAL size on the string itself, so a
    -- UI_SCALE_CHANGED re-applies it (and a suite can audit `__qmPx`). A `px`
    -- that differs from the role above is exactly the mismatch this removed.
    local body = (ns.Skin and type(ns.Skin.PX) == "table" and tonumber(ns.Skin.PX.body)) or 8
    if ns.Skin and type(ns.Skin.TextPx) == "function" then
        ns.Skin.TextPx(fs, tonumber(px) or body)
    end
    return fs
end

--- QM-042 + QM-061: a button label must FIT its own box -- measured, never
--- assumed. The label owns the button's inner height and is justified MIDDLE
--- (build), so the box is fixed and the one free variable is the type size:
--- start from the size the design asked for and, when the string the client
--- would actually draw is taller than the box or wider than the label, step it
--- down until it fits. That is what makes an OUTLINE face (EUI hands QM its
--- flag) or a line-spacing that inflates the glyph box SHRINK the string
--- instead of cutting its bottom off.
--- QM-061: the step is ONE PHYSICAL PIXEL (1/uiScale UI units), not half a
--- point -- a 9.5 step renders 6.08 px at uiScale 0.64 and clips again -- and
--- `maxPx` / `minPx` are stated in PHYSICAL pixels. Returns the UI-unit size
--- the string is left wearing, or nil when this client cannot measure (no
--- GetStringHeight/GetStringWidth) or the label has no box yet.
function Main.FitLabel(fs, maxPx, minPx)
    if type(fs) ~= "table" or type(fs.SetFont) ~= "function"
        or type(fs.GetStringHeight) ~= "function" or type(fs.GetStringWidth) ~= "function"
        or type(fs.GetFont) ~= "function" then
        return nil
    end
    local h = tonumber(fs.GetHeight and fs:GetHeight()) or 0
    local w = tonumber(fs.GetWidth and fs:GetWidth()) or 0
    if h <= 0 or w <= 0 then return nil end          -- no box to fit into yet
    local okFace, face, _, flags = pcall(fs.GetFont, fs)
    if not okFace or type(face) ~= "string" or face == "" then return nil end
    flags = type(flags) == "string" and flags or ""

    -- QM-061: an OUTLINED face draws one DEVICE pixel above and one below the
    -- line box, so the string has to fit inside the box MINUS that outline --
    -- otherwise the step-down hands back a size whose bottom row is still cut.
    -- Skin.Outlined reads the face's own flags (and assumes outlined when they
    -- are unreadable but the skin is the font source); the cost is physical, so
    -- it converts with the sizes.
    local head = 0
    if ns.Skin and type(ns.Skin.Outlined) == "function" then
        if ns.Skin.Outlined(fs) then head = ns.Skin.PhysPx(2) end
    elseif flags:find("OUTLINE", 1, true) then
        head = 2 / Main.Scale()
    end

    local function fits()
        local okH, sh = pcall(fs.GetStringHeight, fs)
        local okW, sw = pcall(fs.GetStringWidth, fs)
        return okH and okW and (tonumber(sh) or 0) <= h - head and (tonumber(sw) or 0) <= w
    end

    local step = 1 / Main.Scale()                    -- one PHYSICAL pixel, in UI units
    local top = math.floor((tonumber(maxPx) or 8) + 1e-6)
    local low = math.max(1, math.floor((tonumber(minPx) or 6) + 1e-6))
    if top < low then top = low end
    for k = top, low, -1 do
        local size = k * step
        fs:SetFont(face, size, flags)
        if fits() then return size end
    end
    fs:SetFont(face, low * step, flags)
    return low * step
end

--- QM-071: the primary action's STATE is its BORDER's alpha, not a filled
--- surface. The player's decision, after two rounds of the CTA reading heavier
--- than the ghost beside it: "make the FILL button like the refresh button but
--- with the border color accented." So the three numbers that used to move a
--- rectangle move four textures instead -- Idle `fill` .75, hover `hover` .90,
--- press `press` .65 -- and a disabled CTA answers the control border, like any
--- other control that is offering nothing. `AddBorder` answers a table of four
--- edges (`{top, bottom, left, right}`), so there is no single texture to tint:
--- every edge is repainted, every step.
---   A button with no `__border` (the REFRESH ghost) is simply untouched here:
--- its outline never moves, which is the whole point of "one shape language,
--- the primary signalled by colour".
local function PaintActionBorder(button, step)
    local edges = type(button) == "table" and rawget(button, "__border") or nil
    if type(edges) ~= "table" then return end
    local act = (ns.Skin and ns.Skin.ACTION) or {
        fill = 0.75, hover = 0.90, press = 0.65,
    }
    if type(button.IsEnabled) == "function" and not button:IsEnabled() then
        for i = 1, #edges do ns.PaintTex(edges[i], C.borderControl) end
        return
    end
    local alpha = act[step] or act.fill
    for i = 1, #edges do ns.PaintTex(edges[i], C.accent, alpha) end
end

--- The primary action (QM-037): `FILL . <n>` while there is a pile -- the count
--- on the button states the effect. QM-071: it is the REFRESH ghost with an
--- accent border -- same ground (`panelAlt`), same hover wash, same ink
--- (`ACT.ghostInk`), same 8 physical px, no letterspacing -- so the footer has
--- ONE button shape and the primary is signalled by colour alone. With nothing
--- due the accent leaves the border entirely (control border, .41 ink) and the
--- button stops taking clicks. The footer note names the recipient, so the CTA
--- does not have to carry a toon name.
local function PaintMailButton(d)
    if not mailButton then return end
    local act = (ns.Skin and ns.Skin.ACTION) or {
        fill = 0.75, hover = 0.90, press = 0.65,
        off = 0.11, offInk = 0.41, ghostInk = 0.70, size = 8, em = 0.06,
    }
    local to = d.targets[1]
    if to == "?" then to = nil end
    local count = to and (d.targetCount[to] or 0) or 0
    local live = count > 0

    mailButton.label:SetText(live and (("FILL %s %d"):format(DOT, count)) or "FILL MAIL")
    -- QM-042: the label states the count, so the fit is re-run on every paint:
    -- a wider string gets a smaller step, never a cut glyph.
    Main.FitLabel(mailButton.label, act.size or 8, 6)   -- QM-061: PHYSICAL px
    mailButton.__to = to
    mailButton.__count = count
    mailButton:SetEnabled(live)
    -- QM-071: the accent is the BORDER now, so the paint restates the button's
    -- own step on four edges instead of tinting a rectangle. A disabled CTA
    -- answers the control border whatever step it was last in, and zeroing the
    -- step here means re-enabling comes back at idle .75, never at a stale hover.
    if not live then mailButton.__step = nil end
    PaintActionBorder(mailButton, mailButton.__step or "fill")
    if live then
        -- One ink for the band: the CTA's label is the ghost's label.
        ns.PaintText(mailButton.label, C.text, act.ghostInk)
    else
        -- .41 is Skin.TextAlpha("section")'s step (Skin.ACTION.offInk carries
        -- the same number): the ink of a control that is offering nothing.
        ns.PaintText(mailButton.label, C.text, act.offInk)
    end

    local note = rawget(mailButton, "note")
    if note then
        note:SetText(live and (("to %s %s %d item%s"):format(to, DOT, count,
            count == 1 and "" or "s")) or "nothing to mail")
    end
end

--- Draw the list from the last scan (`data`) and the view state (filter, folds,
--- muted verdicts). No rescan: typing in the filter box must not touch the bags.
Render = function()
    if not frame or not frame:IsShown() then return end
    local d = data or Analyze({})
    local sections = BuildSections(d)
    -- QM-088: an OPEN resets the folds (OnShow latched it) -- before anything
    -- reads the fold state below, and from THIS pass's own section keys.
    ApplyPendingFolds(sections)

    -- The selection only ever names items that are still in the list AND pass
    -- the filter: a bag refresh drops what left the bags, typing in the filter
    -- drops what it hides. (A folded section keeps its rows selected.)
    local listed = {}
    for _, s in ipairs(sections) do
        for _, r in ipairs(s.rows) do
            local id = type(r.entry) == "table" and r.entry.itemID
            if id then listed[id] = true end
        end
    end
    for id in pairs(selected) do
        if not listed[id] then selected[id] = nil end
    end
    if lastClickedID and not listed[lastClickedID] then
        lastClickedID, lastClickedRowIdx = nil, nil
    end

    for i = 1, #rowPool do rowPool[i]:Hide() end
    for i = 1, #headerPool do headerPool[i]:Hide() end
    visibleRows = {}

    local info = { sections = {}, muted = {}, rowsShown = 0, matched = 0, filter = filterText, selected = SelectedCount() }
    local y, nRows = 0, 0
    local rowStep = Main.RowBox()   -- QM-095: the derived row height, once per pass
    for n, s in ipairs(sections) do
        -- QM-017: sections are spaced, not stacked (the header's own ground and
        -- accent rule never touch the section above).
        if n > 1 then y = y + SECTION_GAP end
        local h = HeaderAt(n)
        h:ClearAllPoints()
        h:SetPoint("TOPLEFT", content, "TOPLEFT", 0, -y)
        PaintHeader(h, s)
        h:Show()
        y = y + HEAD_ROW_H

        local folded = collapsed[s.key] == true
        info.sections[#info.sections + 1] = { key = s.key, verdict = s.verdict,
            label = s.label, to = s.to, count = #s.rows, collapsed = folded,
            mixedAuction = s.mixedAuction or 0 }
        info.matched = info.matched + #s.rows
        if not folded then
            -- QM-017: air under the header rule, and air between rows.
            y = y + HEAD_GAP
            for _, r in ipairs(s.rows) do
                nRows = nRows + 1
                local w = RowAt(nRows)
                local re = type(r.entry) == "table" and r.entry or {}
                visibleRows[#visibleRows + 1] = {
                    itemID = re.itemID,
                    widget = w,
                    isMuted = (s.verdict == "muted"),
                }
                w.__rowIdx = #visibleRows
                w:ClearAllPoints()
                w:SetPoint("TOPLEFT", content, "TOPLEFT", 0, -y)
                FillRow(w, r, s.verdict == "muted")
                -- QM-013: every other drawn row carries a faint band, so a
                -- long list reads across without added lines.
                if ns.Skin then ns.Skin.RowStripe(w, nRows) end
                w:Show()
                y = y + rowStep + ROW_GAP
            end
            -- No trailing gap after a section's last row: SECTION_GAP is the
            -- one that separates it from the next header.
            y = y - ROW_GAP
        end
    end
    info.rowsShown = nRows
    for _, v in ipairs(CycleList()) do
        if Main.MutedRoute(v) then info.muted[#info.muted + 1] = v end
    end

    -- Empty states, in the content area.
    local empty
    if d.total == 0 then
        empty = "Bags are empty"
        if not MailboxOpen() then empty = empty .. "\nNo mailbox open (Fill mail needs one)" end
    elseif #sections == 0 then
        empty = "Nothing matches that filter"
    end
    emptyFS:SetText(empty or "")
    if empty then emptyFS:Show() else emptyFS:Hide() end
    info.empty = empty

    content:SetHeight(math.max(y + 4, 100))
    UpdateBulkBar()
    SyncCombatState()
    if scroll and scroll.UpdateScrollChildRect then
        scroll:UpdateScrollChildRect()
    end
    -- A shorter list must not leave the view scrolled past its end.
    if scroll and scroll.GetVerticalScrollRange then
        local range = tonumber(scroll:GetVerticalScrollRange()) or 0
        if (tonumber(scroll:GetVerticalScroll()) or 0) > range then
            scroll:SetVerticalScroll(range)
        end
    end

    local text = SummaryText(d)
    if filterText ~= "" then text = text .. " " .. DOT .. " showing " .. info.matched end
    summaryFS:SetText(text)
    info.summary = text

    PaintMailButton(d)
    info.mailButton = mailButton and mailButton.label:GetText() or nil
    -- QM-037: the footer note names the recipient; the button re-states its own
    -- count. Both are display state (never a verdict), so /fac debug can quote
    -- exactly what the footer says.
    info.footNote = mailButton and rawget(mailButton, "note") and mailButton.note:GetText() or nil
    info.mailEnabled = mailButton and mailButton:IsEnabled() and true or false
    -- QM-018: headers are pooled, so the drop outline has to be re-asked for on
    -- every draw (a header redrawn while an item was on the cursor keeps it).
    Main.SyncDropTargets()
    -- QM-052: what this draw ACTUALLY put on each row, in draw order, so a
    -- manual Refresh can tell "the data moved" from "the paint moved".
    local snap = {}
    for i, v in ipairs(visibleRows) do
        local w = v.widget
        snap[i] = tostring(w.chip.label:GetText()) .. "|" .. tostring(w.reason:GetText())
    end
    painted = snap
    layout = info
end
Main.Render = Render

--- Re-scan the bags, judge every stack, then draw. `manual` is set by the two
--- player-facing entry points (the REFRESH button, /fac rescan): those report
--- one line about what moved. Every automatic pass stays quiet (QM-052).
Refresh = function(manual)
    if not frame or not frame:IsShown() then return end
    local rows = {}
    if Judge and Judge.Verdicts then
        local ok, r = pcall(Judge.Verdicts, Judge)
        if not ok then
            -- Never swallow this again: the blank window was this pcall hiding a
            -- runtime throw. Print once per Refresh so the player sees the cause.
            Judge.lastError = tostring(r)
            ns.Print("verdicts failed: " .. tostring(r))
        elseif type(r) == "table" then
            Judge.lastError = nil
            rows = r
        end
    end
    -- QM-052: what moved in the DATA on this pass, against the previous one.
    local changed, pass = 0, {}
    for i, row in ipairs(rows) do
        local key = RowKey(row, i)
        pass[key] = RowSig(row)
        if not lastPass or lastPass[key] ~= pass[key] then changed = changed + 1 end
    end
    lastPass = pass
    local paintBefore = painted
    data = Analyze(rows)
    -- QM-080: the ORDERS tab's readings come from THIS pass. Observe() is a
    -- table walk over rows this scan already produced, never a second scan, and
    -- it returns immediately while the feature flag is off.
    if ns.Orders and type(ns.Orders.Observe) == "function" then
        pcall(ns.Orders.Observe, rows)
    end
    Render()
    if manual then
        -- QM-052: ...and what moved on SCREEN. changed>0 with repainted=0 is
        -- the paint reusing a pooled row without re-setting its text; changed=0
        -- is an input that did not move. One line, both answers.
        local repainted, n = 0, math.max(#(paintBefore or {}), #(painted or {}))
        for i = 1, n do
            local a = paintBefore and paintBefore[i]
            local b = painted and painted[i]
            if a ~= b then repainted = repainted + 1 end
        end
        local line = ("refresh: rows=%d changed=%d"):format(#rows, changed)
        if changed > 0 then line = line .. (" repainted=%d"):format(repainted) end
        ns.Print(line)
    end
end
Main.Refresh = Refresh

--- What the last Render drew: { sections = { {key, verdict, label, to, count,
--- collapsed, mixedAuction} }, rowsShown, matched, filter, muted, summary, empty,
--- mailButton, footNote, mailEnabled }. nil until the window has drawn once.
--- QM-199: `lowStock`/`stock` are gone with the LOW STOCK strip and the floor
--- pass behind it.
--- QM-091: `mixedAuction` is the count of those rows whose OWN verdict is
--- "auction" -- on a regular toon the Mail section the bank-alt rule feeds
--- carries them, and /fac debug proves they stayed auction rows.
--- Read-only, for /fac debug.
function Main.LayoutInfo() return layout end

--- QM-069: where the header mark is drawn, for /fac debug -- its size in UI
--- units, its top-left corner in WINDOW coordinates and that size in device
--- pixels. No geometry is re-derived: the size comes from the built texture
--- when the client answers it, the corner from the pose BuildHeader recorded
--- (a texture's own GetLeft/GetTop answer SCREEN coordinates, not the window's,
--- so they are deliberately not used for x/y). nil until the window is built.
--- QM-075: it also answers WHY the mark could be invisible -- the texture's own
--- draw layer and sublevel (SimpleRegionAPI:GetDrawLayer on 16001), the host
--- frame's level against the window's, the host's live mouse state
--- (SimpleScriptRegionAPI:IsMouseEnabled) and whether it is shown. Every live
--- read falls back to what BuildHeader recorded, so the line still prints on a
--- client that answers nil (and in the harness).
function Main.HeaderMarkInfo()
    local mark = Main.headerMark
    local pose = Main.headerMarkPose
    if type(mark) ~= "table" or type(pose) ~= "table" then return nil end
    local function size(fn, fallback)
        if type(fn) == "function" then
            local ok, v = pcall(fn, mark)
            v = ok and tonumber(v) or nil
            if v and v > 0 then return v end
        end
        return fallback
    end
    local function live(obj, name)
        if type(obj) ~= "table" then return nil end
        local fn = obj[name]
        if type(fn) ~= "function" then return nil end
        -- GetDrawLayer answers (layer, sublevel): pass every value through.
        local ok, a, b = pcall(fn, obj)
        if ok then return a, b end
        return nil
    end
    local w = size(mark.GetWidth, pose.px)
    local h = size(mark.GetHeight, pose.px)
    local scale = Main.Scale()
    local host = Main.headerMarkHost
    local layer, sublevel = live(mark, "GetDrawLayer")
    local hostLevel = live(host, "GetFrameLevel")
    local frameLevel = pose.frameLevel
    local mouse = live(host, "IsMouseEnabled")
    local shown = live(host, "IsShown")
    return {
        w = w, h = h, left = pose.left, top = pose.top, device = w * scale,
        layer = (type(layer) == "string" and layer) or pose.layer,
        sublevel = tonumber(sublevel) or pose.sublevel,
        hostLevel = tonumber(hostLevel) or pose.hostLevel,
        frameLevel = tonumber(frameLevel) or 0,
        mouse = (mouse == nil) and (pose.mouse ~= false) or (mouse and true or false),
        shown = (shown == nil) and true or (shown and true or false),
        -- QM-229: the art the badge draws (the 128px master). The plate and the
        -- serif F are retired, so the two facts a "the logo is wrong" report
        -- needs are the PATH and the size, not an ink word and a face name.
        art = pose.art,
    }
end

--- True while the mailbox is what put the window up (QM-010). Read-only, for
--- /fac debug; MAIL_CLOSED clears it when it takes the window back down.
function Main.MailboxAutoOpened() return mailAutoOpened and true or false end

--- QM-193: print each delivery-cap sentence once (two stacks of one item make
--- the same sentence twice). Every refusal names the gate that fired -- never a
--- silent no-op, and never a row removed from the list.
local function PrintCaps(caps)
    local said = {}
    for _, sentence in ipairs(type(caps) == "table" and caps or {}) do
        if type(sentence) == "string" and sentence ~= "" and not said[sentence] then
            said[sentence] = true
            ns.Print(sentence)
        end
    end
end

--- Fill the Send Mail page for the biggest mail pile (the first Mail section).
--- Same guards as ever: Mail:Fill refuses without a mailbox, in combat, or for
--- yourself, and its reason is printed. The bags are re-read first, because
--- stack positions move between a redraw and the click.
function Main.FillMail()
    local rows = {}
    local ok, r = pcall(Judge.Verdicts, Judge)
    if ok and type(r) == "table" then rows = r end
    -- QM-034: the same filter the window draws with, so /fac mail can never send
    -- a quest item the list does not show.
    rows = ShownRows(rows)
    -- QM-193: what the destination's own floor refused or trimmed this scan.
    local caps = Judge.DeliveryCaps and Judge.DeliveryCaps() or nil
    -- QM-019b: gold rides even when the item pile is EMPTY. In that case the
    -- recipient is the BANK ALT (the only toon the gold rule ever pays); the
    -- surplus is resolved for a gold-only mail instead of the old early
    -- return that skipped the money entirely.
    local money, moneyHint = nil, nil
    local function MoneyFor(target)
        if ns.Gold and ns.Gold.FillMailMoney then
            local okMoney, gotMoney, hint = pcall(ns.Gold.FillMailMoney, target)
            if okMoney then return gotMoney, hint end
            return nil, hint
        end
        return nil, nil
    end
    -- QM-117: resolve the ITEM target first, but an empty pile no longer ends
    -- the Fill. MailTargets() lists item rows only, so "nothing worth mailing"
    -- used to return below BEFORE the bank alt was ever consulted and the
    -- player's surplus never rode -- the report "gold balancing when there are
    -- no items to send does not work". With no item target, the gold rule's
    -- only recipient (the bank alt) is asked instead.
    local to = MailTargets(rows)[1]
    if to == "?" then to = nil end          -- a mail row with no usable name
    local items
    if to then
        local pile = {}
        for _, row in ipairs(rows) do
            -- QM-029: the bank-alt rule's auction rows are on this Fill too.
            if DeliveryTo(row) == to then pile[#pile + 1] = row end
        end
        local _, got = Judge:FirstDeliveryFrom(pile)
        items = got
        if items then
            money, moneyHint = MoneyFor(to)
        end
    end
    if not items then
        -- No mailable item pile. The gold rule is OFF when no keep-amount is set
        -- (Gold.FillMailMoney's own first gate), so an unconfigured player keeps
        -- the old generic line instead of being nagged about a rule they never
        -- turned on -- including the bank alt with no keep set.
        local keepOn = ns.Gold and ns.Gold.Keep and (tonumber(ns.Gold.Keep()) or 0) > 0
        if type(caps) == "table" and #caps > 0 then
            -- QM-193: the pile is empty because the destination's own floor is
            -- satisfied -- say WHICH gate, never the generic "nothing to mail".
            PrintCaps(caps)
            if not keepOn then return end
        elseif not keepOn then
            ns.Print("Nothing to mail right now.")
            return
        end
        local bank = (ns.Alts and ns.Alts.Bank) and ns.Alts:Bank() or nil
        if bank == "" then bank = nil end
        money, moneyHint = MoneyFor(bank)
        if not money then
            -- QM-117: every refusal names the gate that fired -- no surplus (with
            -- both numbers), no bank alt, or "you ARE the bank alt" -- instead of
            -- the generic line that read in game as "the button does nothing".
            ns.Print(moneyHint or "Nothing to mail right now.")
            return
        end
        to, items = bank, {}                -- QM-010's gold-only mail
    end
    local filled, why = Mail:Fill({ to = to, items = items, money = money })
    if not filled then
        ns.Print(why or "couldn't fill the mail")
        return
    end
    -- QM-193: what the floor budget kept off this mail (the summary line above
    -- says what rode; this says what did not, and why).
    if type(caps) == "table" and #caps > 0 then PrintCaps(caps) end
    -- Printed even when `money` is nil: a refusal is the explanation for the
    -- empty Send Money field (QM-014: no more silent nils).
    if moneyHint then ns.Print(moneyHint) end
end

-- BAG_UPDATE fires in bursts while looting; a rescan per event stutters the
-- client, so collapse them into one refresh.
local refreshQueued = false
local function QueueRefresh()
    if refreshQueued then return end
    refreshQueued = true
    C_Timer.After(0.25, function()
        refreshQueued = false
        Refresh()
    end)
end

function Main:Toggle()
    if not frame then Main:Build() end
    if frame:IsShown() then
        frame:Hide()
    else
        -- OnShow already refreshes (a full scan + redraw); the extra Refresh() here
        -- ran the whole pipeline twice per open, three times from the mailbox
        -- (0.19.5).
        frame:Show()
    end
end

-- Strip UIPanelScrollFrameTemplate's bulky arrows and track while keeping
-- native ScrollFrame mouse-wheel and drag scrolling intact.
local function StyleScrollBar(sf)
    local name = sf.GetName and sf:GetName()
    local sb = (name and _G[name .. "ScrollBar"]) or sf.ScrollBar
    if not sb then return end
    local sbName = sb.GetName and sb:GetName() or ""

    for _, key in ipairs({ "ScrollUpButton", "ScrollDownButton", "Back", "Forward" }) do
        local btn = sb[key] or (sbName ~= "" and _G[sbName .. key])
        if btn then
            if btn.EnableMouse then btn:EnableMouse(false) end
            if btn.SetAlpha then btn:SetAlpha(0) end
            if btn.Hide then btn:Hide() end
        end
    end

    for _, key in ipairs({ "Top", "Middle", "Bottom", "ScrollBarTop", "ScrollBarMiddle", "ScrollBarBottom", "Track" }) do
        local art = sf[key] or sb[key]
            or (name and _G[name .. key])
            or (sbName ~= "" and _G[sbName .. key])
        if type(art) == "table" then
            if art.SetAlpha then art:SetAlpha(0) end
            if art.Hide then art:Hide() end
        end
    end

    local thumb = (sb.GetThumbTexture and sb:GetThumbTexture())
        or (sb.Track and sb.Track.Thumb)
    if sb.GetRegions then
        local regions = { sb:GetRegions() }
        for i = 1, #regions do
            local r = regions[i]
            if r and r ~= thumb and r.IsObjectType and r:IsObjectType("Texture") then
                r:SetAlpha(0)
            end
        end
    end

    sb:ClearAllPoints()
    sb:SetPoint("TOPRIGHT", sf, "TOPRIGHT", 10, -2)
    sb:SetPoint("BOTTOMRIGHT", sf, "BOTTOMRIGHT", 10, 2)
    sb:SetWidth(6)
    sb:EnableMouse(true)
    sb:SetFrameLevel((sf:GetFrameLevel() or 1) + 5)
    sf.scrollBarHideable = true

    if thumb then
        thumb:SetTexture(WHITE8X8)
        thumb:SetTexCoord(0, 1, 0, 1)
        ns.PaintTex(thumb, C.thumb)
        -- QM-218: the thumb is 2 DEVICE pixels wide (4 hovering); a bare 2 is
        -- 3.13 device px at the player's uiScale 0.64.
        local thumbPx = (ns.Skin and type(ns.Skin.PhysPx) == "function") and ns.Skin.PhysPx(2) or 2
        thumb:SetWidth(thumbPx)

        local function FitThumb()
            local view = sf.GetHeight and sf:GetHeight() or 0
            local track = sb.GetHeight and sb:GetHeight() or 0
            if view <= 0 or track <= 0 then return end
            local sbMax = 0
            if sb.GetMinMaxValues then
                local _, hi = sb:GetMinMaxValues()
                sbMax = tonumber(hi) or 0
            end
            local range = math.max(sf.GetVerticalScrollRange and (sf:GetVerticalScrollRange() or 0) or 0, sbMax)
            if range <= 0 then
                thumb:SetHeight(track)
            else
                thumb:SetHeight(math.max(24, math.min(track, track * view / (view + range))))
            end
        end

        if sb.HookScript then
            sb:HookScript("OnEnter", function()
                thumb:SetWidth(thumbPx * 2)
                ns.PaintTex(thumb, C.thumbHi)
            end)
            sb:HookScript("OnLeave", function()
                thumb:SetWidth(thumbPx)
                ns.PaintTex(thumb, C.thumb)
            end)
            sb:HookScript("OnShow", FitThumb)
            pcall(sb.HookScript, sb, "OnMinMaxChanged", FitThumb)
        end
        if sf.HookScript then
            sf:HookScript("OnScrollRangeChanged", FitThumb)
            sf:HookScript("OnSizeChanged", FitThumb)
        end
        FitThumb()
    end
end

-- --------------------------------------------------------------- QM-197: resize
-- The window is resizable from ONE grip (bottom-right). Everything a resize
-- changes is derived here and NOWHERE else: `L` is the layout table every row,
-- header, label and page reads, and `resizeInfo` is the one line /fac debug
-- prints so a player report ("it did not resize") has an answer.
--
-- QM-232 KILL SWITCH: the whole path below is behind ONE flag,
-- `ns.db.flags.resize`, read at call time and OFF unless it is exactly `true`.
-- While it is off there is no grip frame, no client bounds stated and no way to
-- size the window at all -- the code stays (it is the QM-197/QM-230 path, not a
-- deleted feature), the path does not exist. Re-enable with:
--   /run FacteurDB.flags = FacteurDB.flags or {}; FacteurDB.flags.resize = true
--   then /reload
-- (nil-safe: `ns.BindDB` never creates `db.flags`, so the short line
-- `/run FacteurDB.flags.resize = true` throws on a pristine save.)
-- The GRIP and the client bounds are stated when the frame is BUILT, so a flip
-- to ON lands on the next /reload; nothing hot-adds the grip into a live window.
-- A flip to OFF is answered by the very next layout pass (the derivation stops
-- measuring the frame and a stray size is put straight back); the grip already
-- built stays until /reload and a drag of it snaps back.
--
-- Session-only by design: a resize is display state like `collapsed` or the
-- selected tab, so it resets on /reload and never enters SavedVariables (the
-- card's v1 default; persisting it would need a per-character key and a place
-- in the DB migration).
local resizeInfo = {
    resizable = false, bounds = false,
    minW = WIN_W, minH = WIN_H, maxW = WIN_W, maxH = WIN_H,
    w = WIN_W, h = WIN_H, scale = 1,
    clamped = nil, drags = 0, layouts = 0,
}
Main.resizeInfo = resizeInfo

--- Is the QM-197 resize path switched on? QM-232: OFF by default -- the player
--- asked for it gone ("it's buggy af"), so the grip, the client bounds and the
--- StartSizing path exist only on an explicit `true`:
---   /run FacteurDB.flags = FacteurDB.flags or {}; FacteurDB.flags.resize = true
---   (then /reload)
--- Read at CALL time in the ItemIndex.AucOn style (never cached in a local, so
--- a flag written by hand during a session is answered by every later caller),
--- and read from nowhere else: this function is the one reader of the flag.
function Main.ResizeOn()
    local db = type(ns.db) == "table" and ns.db or nil
    local flags = db and db.flags
    if type(flags) ~= "table" then return false end
    return flags.resize == true
end

-- The grip's own size in PHYSICAL pixels: one control, the same 16 px corner at
-- 0.64 / 0.7 / 1.0 (a UI-unit draw would be 10 px of nothing at 0.64).
local GRIP_PHYS = 16
local relayoutGen, sizingGuard = 0, false

--- The screen ceiling, in UI units. FacteurFrame is a child of UIParent, so
--- UIParent's own width/height are the SAME units SetSize/SetResizeBounds take
--- (no device-pixel arithmetic anywhere) and they re-derive when the UI scale
--- changes. The floor is this addon's minimum, never the screen's.
function Main.Bounds()
    local w, h
    local parent = (frame and type(frame.GetParent) == "function" and frame:GetParent())
        or rawget(_G, "UIParent")
    if parent and type(parent.GetWidth) == "function" then
        local okW, pw = pcall(parent.GetWidth, parent)
        local okH, ph = pcall(parent.GetHeight, parent)
        w = okW and tonumber(pw) or nil
        h = okH and tonumber(ph) or nil
    end
    local margin = 2 * 8                       -- 8 UI units of air on each side
    local maxW = (w and w > 0) and math.floor(w - margin) or WIN_W
    local maxH = (h and h > 0) and math.floor(h - margin) or WIN_H
    if maxW < WIN_W then maxW = WIN_W end
    if maxH < WIN_H then maxH = WIN_H end
    return WIN_W, WIN_H, maxW, maxH
end

--- Re-state the client's own resize bounds: floor = the default size, roof =
--- what fits the screen now. `SetResizeBounds` is the Camelot client's call
--- (SimpleFrameAPI); a build that ever lacks it leaves `bounds=false` here and
--- the OnSizeChanged clamp below is still the floor -- never a silent no-op.
---
--- QM-232: while the flag is OFF this states NOTHING to the client. The
--- tempting shortcut -- `SetResizeBounds(WIN_W, WIN_H, WIN_W, WIN_H)` to pin the
--- size -- is exactly what not to do: it hands the client a min == max and an
--- error path when anything asks. Leave the client's own default bounds alone and
--- simply never offer a path to size (no grip, no StartSizing); the reported
--- floor/roof are the default size because nothing can grow.
function Main.ApplyBounds()
    if not Main.ResizeOn() then
        -- OFF: nothing is stated to the client and nothing claims to be
        -- resizable; the reported floor/roof are the default size.
        resizeInfo.resizable = false
        resizeInfo.bounds = false
        resizeInfo.minW, resizeInfo.minH = WIN_W, WIN_H
        resizeInfo.maxW, resizeInfo.maxH = WIN_W, WIN_H
        return WIN_W, WIN_H, WIN_W, WIN_H
    end
    local minW, minH, maxW, maxH = Main.Bounds()
    resizeInfo.minW, resizeInfo.minH = minW, minH
    resizeInfo.maxW, resizeInfo.maxH = maxW, maxH
    if frame and type(frame.SetResizeBounds) == "function" then
        local ok = pcall(frame.SetResizeBounds, frame, minW, minH, maxW, maxH)
        resizeInfo.bounds = ok and true or false
    else
        resizeInfo.bounds = false
    end
    return minW, minH, maxW, maxH
end

--- ONE derivation, applied to every width this file owns, then handed to the
--- pages and redrawn. A wider window grows the CONTENT area (scroll child, rows,
--- headers, name column), never a gap: the reason column and the chip keep
--- their widths. A taller window needs nothing here -- the scroll viewport is
--- anchored to the frame's bottom, so it shows more rows by itself.
function Main.ApplyLayout()
    if not frame then return end
    -- QM-232: with the resize path off the window's size is a constant, so the
    -- derivation reads WIN_W/WIN_H and nothing else -- a live frame left at
    -- another size (a session that resized before the flag went off) can never
    -- leak into the layout. With it on, today's path: measure what it is now.
    local w, h
    if Main.ResizeOn() then
        w = tonumber(frame:GetWidth()) or WIN_W
        h = tonumber(frame:GetHeight()) or WIN_H
        if w < WIN_W then w = WIN_W end
        if h < WIN_H then h = WIN_H end
    else
        w, h = WIN_W, WIN_H
    end
    L.w, L.h = w, h
    L.content = w - GUTTER
    L.label = L.content - 33 - 8 - REASON_W - 8 - CHIP_W - 10
    resizeInfo.w, resizeInfo.h = w, h
    resizeInfo.scale = Main.Scale()
    resizeInfo.layouts = resizeInfo.layouts + 1
    if content then content:SetWidth(L.content) end
    if emptyFS then emptyFS:SetWidth(L.content - 60) end
    -- The pools take their widths on the next draw (RowAt/HeaderAt), but the
    -- pass can land between two draws: set both numbers now, so no row keeps the
    -- old box even for one frame.
    for i = 1, #rowPool do
        local r = rowPool[i]
        r:SetWidth(L.content)
        if r.label then r.label:SetWidth(L.label) end
        if r.hint then r.hint:SetWidth(L.label) end
    end
    for i = 1, #headerPool do headerPool[i]:SetWidth(L.content) end
    -- The pages are anchored to the frame's two edges (Tabs), so they follow by
    -- themselves; what they must re-derive is their own COLUMN table.
    if ns.Tabs and type(ns.Tabs.Resize) == "function" then
        pcall(ns.Tabs.Resize, frame, L)
    end
    Main.ApplyBounds()
    Render()
end

--- Coalesce the layout pass: an engine drag fires OnSizeChanged once per step,
--- and a full Render (which re-analyses the judged list) is not a per-pixel
--- job. A newer resize invalidates the pending pass, so a reload cannot stack
--- tickers and the last size always wins. `now` = apply synchronously (a drag
--- end, a scale change) instead of on the next tick.
function Main.Relayout(now)
    relayoutGen = relayoutGen + 1
    local gen = relayoutGen
    local function apply()
        if gen ~= relayoutGen then return end
        Main.ApplyLayout()
    end
    local timer = rawget(_G, "C_Timer")
    if now or type(timer) ~= "table" or type(timer.After) ~= "function" then
        apply()
        return
    end
    timer.After(0.05, apply)
end

--- OnSizeChanged: the floor is applied HERE as well as through the client's own
--- bounds, because "never below 620x560" must hold on a build whose
--- SetResizeBounds call is refused (that is the named reason /fac debug carries).
---
--- QM-232: with the flag OFF the clamp is the whole size, not just the floor --
--- a stray SetSize (another addon, a leftover drag, a probe) is put back to
--- WIN_W x WIN_H and named in resizeInfo. The layout must never see a width the
--- kill switch does not own. With it ON this is today's floor-only clamp.
function Main.OnSize(_, w, h)
    if not frame then return end
    local on = Main.ResizeOn()
    local cw = tonumber(w) or tonumber(frame:GetWidth()) or L.w
    local ch = tonumber(h) or tonumber(frame:GetHeight()) or L.h
    local fw, fh = cw, ch
    if on then
        if fw < WIN_W then fw = WIN_W end
        if fh < WIN_H then fh = WIN_H end
    else
        fw, fh = WIN_W, WIN_H
    end
    if fw ~= cw or fh ~= ch then
        if on then
            resizeInfo.clamped = ("min %dx%d"):format(WIN_W, WIN_H)
        else
            resizeInfo.clamped = ("fixed %dx%d (resize off)"):format(WIN_W, WIN_H)
        end
        if not sizingGuard then
            sizingGuard = true
            pcall(frame.SetSize, frame, fw, fh)
            sizingGuard = false
        end
    end
    Main.Relayout(false)
end

--- The window's own display events, on one frame with a handler table (the
--- house rule: one event frame, no OnUpdate poll -- both of these fire).
function Main.OnDisplayEvent(event)
    if event == "UI_SCALE_CHANGED" then
        -- Every physical-pixel size is Skin's to re-state; the WINDOW's numbers
        -- (the screen ceiling, the derived widths) are this file's, so the whole
        -- layout re-derives on the spot.
        Main.ApplyBounds()
        Main.Relayout(true)
    end
end

--- The grab corner: its own Button, created LAST so it outranks the pages
--- (which sit at Tabs.PAGE_LEVEL). The title band's drag stays MOVE; this is the
--- only SIZING handle in the window. One glyph: a solid STEPPED WEDGE (QM-230)
--- painted from the control-border token, with the header buttons' own hover
--- pair as its two states.
---
--- QM-232: with the flag OFF this creates NOTHING -- no `FacteurResizeGrip`
--- frame exists at all. A frame that is built and hidden is the classic miss:
--- it still eats the mouse (a hidden frame keeps its hit rect on this client)
--- and a probe reads `_G.FacteurResizeGrip ~= nil` as "the grip is there".
function Main.BuildGrip(px)
    if not frame then return nil end
    if not Main.ResizeOn() then return nil end
    px = tonumber(px) or Pixel(frame)
    local size = Main.PhysPx(GRIP_PHYS)
    -- QM-230: a whole number of PHYSICAL pixels as UI units. The physical value
    -- is rounded FIRST -- a scale-derived 3.9999 px must not become a half row
    -- -- and then converted; flooring the UI-unit value instead is the classic
    -- bug (at 0.711 a floored 16 UI units draws 11.376 device px).
    local function PhysInt(n)
        return Main.PhysPx(math.floor((tonumber(n) or 0) + 0.5))
    end
    local level = (tonumber(frame.GetFrameLevel and frame:GetFrameLevel()) or 1)
    local pageLevel = tonumber(ns.Tabs and ns.Tabs.PAGE_LEVEL) or 0
    local grip = CreateFrame("Button", "FacteurResizeGrip", frame)
    grip:SetSize(size, size)
    grip:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -px, px)
    grip:SetFrameLevel(level + pageLevel + 1)
    grip:EnableMouse(true)
    grip:RegisterForDrag("LeftButton")
    grip:SetScript("OnDragStart", function()
        if InCombat() then
            -- Named, never silent: the player pressed the grip and nothing moved.
            ns.Print("resize: refused in combat - the window cannot be sized there")
            return
        end
        resizeInfo.drags = resizeInfo.drags + 1
        local ok = pcall(frame.StartSizing, frame, "BOTTOMRIGHT")
        if not ok then
            ns.Print("resize: the client refused StartSizing - the window keeps its size")
        end
    end)
    grip:SetScript("OnDragStop", function()
        pcall(frame.StopMovingOrSizing, frame)
        -- Immediate: the drag is over, so the last size is the one to draw.
        Main.Relayout(true)
    end)
    -- QM-230: the glyph is a SOLID STEPPED WEDGE, not three hairlines. Three
    -- bars, 2 whole physical px tall each, widths stepping DOWN as they rise out
    -- of the corner (12 / 8 / 4 inside the 16 px box, 4 px per step = a
    -- 45-degree staircase), right edges flush against the box's right edge less
    -- one 2 px pad. Three 1 px rows at 0.30 alpha eight px apart read as debris
    -- beside the corner and said nothing about dragging (the player's report);
    -- a filled wedge is the standard resize handle. QM-061's rule still holds:
    -- no rotation, nothing a rasteriser filters to mush, and every offset is
    -- stated in WHOLE physical pixels so no bar lands on a half row.
    local ink = (C.borderControl) or { 1, 1, 1, 0.30 }
    -- The ink's two states are the TITLE BAND'S OWN PAIR (QM-230): its
    -- MINIMIZE / CLOSE buttons wear the dim text step at rest and the primary
    -- one while the cursor is over them (their Paint(C.textDim) / Paint(C.text)
    -- scripts below). Same white, same ramp, so the grip brightens the way the
    -- header's buttons already do -- no new colour and no new number. A theme
    -- that publishes a flat ramp cannot flatten the handle's feedback (the
    -- fallback pair then stands), and rest never drops under the 0.45 floor a
    -- solid handle needs.
    local rest, hot = 0.72, 1.00
    if type(C.textDim) == "table" and tonumber(C.textDim[4]) then rest = C.textDim[4] end
    if type(C.text) == "table" and tonumber(C.text[4]) then hot = C.text[4] end
    -- rest never drops under the 0.45 floor a solid handle needs, and the pair
    -- must BRIGHTEN: a theme publishing a flat ramp (or a dim step at the floor)
    -- cannot leave the grip with no feedback -- the fallback pair then stands.
    if rest < 0.45 then rest = 0.45 end
    if not (hot > rest) then rest, hot = 0.72, 1.00 end
    local GRIP_ROWS = 3
    local GRIP_PAD_PHYS = 2       -- air between the wedge and the window's corner
    local GRIP_ROW_PHYS = 2       -- each bar: TWO physical px tall
    local GRIP_STEP_PHYS = 4      -- 2 tall + 2 gap, so the wedge rises at 45 deg
    local rows = {}
    for i = 1, GRIP_ROWS do
        local wide = GRIP_PHYS - 2 * GRIP_PAD_PHYS - (i - 1) * GRIP_STEP_PHYS
        local lift = GRIP_PAD_PHYS + (i - 1) * GRIP_STEP_PHYS
        local bar = Solid(grip, "OVERLAY", 1, ink, rest)
        bar:SetPoint("BOTTOMRIGHT", grip, "BOTTOMRIGHT", -PhysInt(GRIP_PAD_PHYS), PhysInt(lift))
        bar:SetSize(PhysInt(wide), PhysInt(GRIP_ROW_PHYS))
        rawset(bar, "__name", "FacteurResizeGripRow" .. i)
        rows[i] = bar
    end
    rawset(grip, "__rows", rows)
    rawset(grip, "__ink", ink)
    rawset(grip, "__rest", rest)
    rawset(grip, "__hot", hot)
    -- Hover: the three bars repaint together, so the wedge never flickers row
    -- by row; OnLeave puts the resting state back.
    local function PaintRows(self, alpha)
        local list = rawget(self, "__rows") or {}
        for i = 1, #list do ns.PaintTex(list[i], ink, alpha) end
    end
    grip:SetScript("OnEnter", function(self) PaintRows(self, hot) end)
    grip:SetScript("OnLeave", function(self) PaintRows(self, rest) end)
    Main.grip = grip
    return grip
end

-- The build. Frames are created once and reused.
function Main:Build()
    if frame then return frame end
    frame = CreateFrame("Frame", "FacteurFrame", UIParent, "BackdropTemplate")
    -- QM-232: the open size is the constant, whatever any other state says. No
    -- size is restored from the save (there is no such key) and with the resize
    -- path off nothing can move it: OnSize puts a stray size straight back.
    frame:SetSize(WIN_W, WIN_H)
    frame:SetPoint("CENTER")
    frame:SetMovable(true)
    frame:EnableMouse(true)
    frame:SetClampedToScreen(true)
    frame:SetFrameStrata("DIALOG")
    frame:SetToplevel(true)
    frame:RegisterForDrag("LeftButton")
    frame:SetScript("OnDragStart", function(self) self:StartMoving() end)
    frame:SetScript("OnDragStop", function(self) self:StopMovingOrSizing() end)

    -- QM-197: the window is RESIZABLE, from the grip built at the end of this
    -- function and from nothing else. `SetResizable`/`SetResizeBounds` are the
    -- Camelot client's (SimpleFrameAPI, verified in the API dump); the floor is
    -- this addon's 620x560 and the roof is the screen at the live UI scale.
    -- QM-232: behind the kill switch. While it is off the frame is never made
    -- resizable and no bounds are stated (ApplyBounds' OFF branch -- the client
    -- keeps its own defaults); the grip below is not built either, so there is
    -- no path to a size.
    if Main.ResizeOn() and type(frame.SetResizable) == "function" then
        local ok = pcall(frame.SetResizable, frame, true)
        resizeInfo.resizable = ok and true or false
    end
    Main.ApplyBounds()
    -- The engine fires this on a grip drag (every step) AND on any SetSize; it
    -- clamps to the floor and schedules ONE coalesced layout pass.
    frame:SetScript("OnSizeChanged", function(_, w, h) Main.OnSize(nil, w, h) end)
    -- ONE events frame for the window's own display events (house rule: one
    -- frame + a handler table, never an OnUpdate poll).
    local events = CreateFrame("Frame", "FacteurDisplayEvents", frame)
    events:RegisterEvent("UI_SCALE_CHANGED")
    events:SetScript("OnEvent", function(_, event) Main.OnDisplayEvent(event) end)
    Main.displayEvents = events

    local px = Pixel(frame)
    local bg = Solid(frame, "BACKGROUND", -7, C.bg)
    bg:SetAllPoints(frame)
    AddBorder(frame, C.border, px)

    local catch = Solid(frame, "BORDER", 6, C.catch)
    catch:SetPoint("TOPLEFT", frame, "TOPLEFT", px, -px)
    catch:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -px, -px)
    catch:SetHeight(px)

    local headDiv = Solid(frame, "BORDER", 6, C.divider)
    headDiv:SetPoint("TOPLEFT", frame, "TOPLEFT", px, -HEAD_H)
    headDiv:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -px, -HEAD_H)
    headDiv:SetHeight(px)

    -- QM-013: the title band under that accent rule (a panel ground plus the
    -- one-pixel catch-light along the top edge), from UI/Skin.lua.
    if ns.Skin then ns.Skin.HeaderBar(frame, HEAD_H, px) end

    frame:SetScript("OnShow", function(self)
        -- QM-088: an open is a fresh start for the folds (every header folded
        -- except LOOK) and, if a mailbox is up, this window is BOUND to that
        -- mailbox session whoever opened it -- MAIL_CLOSED (or walking out of
        -- range) takes it back down.
        -- QM-191: an open is a full open again -- a collapse that is restored
        -- stops being a collapse (OnHide reads this flag), and a minimize that
        -- was queued in combat has nothing left to finish.
        Main.minimized, Main.minimizePending = false, false
        -- QM-211: the floating collapse mark lives only while the window is
        -- down, so EVERY open path -- the ring, /fac, the mailbox, Toggle --
        -- takes it away here, not one at a time.
        Main.HideCollapse()
        -- QM-243: the window wears the saved fade again (and the lift, if the
        -- cursor is already in it). One call -- the value and the panels' alpha
        -- come from ns.Fade, never from this handler.
        if ns.Fade and type(ns.Fade.Sync) == "function" then pcall(ns.Fade.Sync) end
        foldsPending = true
        mailboxBound = MailboxOpen()
        ns.Eui.PaintShell(frame)
        if not InCombat() then
            pcall(self.EnableKeyboard, self, true)
            if self.SetPropagateKeyboardInput then
                pcall(self.SetPropagateKeyboardInput, self, true)
            end
        end
        -- QM-014: opening the window IS the rescan (this is what the Rescan
        -- button used to do); Refresh -> Judge:Verdicts -> Scan:All reads the bags.
        Refresh()
    end)
    frame:SetScript("OnHide", function()
        CancelDrag()
        HideMenu()
        -- QM-243: a hidden window is not hovered -- the lift is dropped here so
        -- the next open starts from the saved value, and the presence check dies
        -- on its own next look (nothing is shown). The mark, a child of
        -- UIParent, never wore the fade and is untouched.
        if ns.Fade and type(ns.Fade.Close) == "function" then pcall(ns.Fade.Close) end
        -- A closed window forgets what was selected: reopening starts clean.
        -- QM-191: a MINIMIZE is a COLLAPSE, not a close -- the header's "_" sets
        -- Main.minimized before hiding, so the icon brings the window back to
        -- the same working set (the selection is view state, like the tab and
        -- the filter text). OnShow clears the flag.
        if not Main.minimized then
            if Main.ClearSelection then Main.ClearSelection() end
        end
        Main.minimizePending = false
        if keepPrompt then keepPrompt:Hide() end
        if filterBox then filterBox:ClearFocus() end
        -- The drop backstop must not remember across a close: a stale `seen` plus
        -- an empty cursor applied a verdict for an item that was never dropped the
        -- next time the window opened (0.19.4).
        Main.Drop.seen, Main.Drop.armed = nil, false
        -- Whoever put it up last, it is closed now: the mailbox no longer owns
        -- the window. QM-088: reopening it by hand is the player's call again --
        -- and if a mailbox is up, the next open BINDS it to that session anew.
        mailAutoOpened = false
        -- QM-088: a closed window is bound to nothing.
        mailboxBound = false
    end)

    -- QM-247: the ITEMS page. The window's own content -- filter row, list, bulk
    -- bar, footer, summary line -- is parented HERE from now on, so Tabs' Apply
    -- hides it with SETTINGS / STOCK / ORDERS. Built before every builder below
    -- (they parent into it as they make their widgets) and adopted by
    -- ns.Tabs.Install, which registers it as `S.pages.items`: one page object,
    -- never a second frame.
    Main.itemsPage = ns.Tabs.NewPage(frame, HEAD_H, "FacteurItemsPage", (frame:GetFrameLevel() or 1) + 1)

    -- The rest of the window is built by the parts below, in the order the old single function
    -- made them (frame levels follow creation order). Lua 5.1 allows 60 upvalues per function and
    -- this one outgrew that (QM-009 round 2: the client refused the whole file at load), so each part
    -- is its own function. They hang on Main, not on file-level locals, to leave the 200-locals cap
    -- alone. tools/harness/upvalues.js (run by check.js) fails the build if any function goes over.
    Main.BuildInput()
    Main.BuildHeader()
    -- QM-211: the floating collapse mark, once, with the rest of the window
    -- (after BuildHeader -- it reads the badge's recorded rect).
    Main.BuildCollapseButton()
    Main.BuildFilterRow(px)
    Main.BuildList()
    Main.BuildBulkBar(px)
    Main.BuildFooter(px)
    Main.BuildDropTargets()
    -- QM-032: the tab bar and the SETTINGS / GOLD pages. Last, so every page is
    -- raised above everything the list built (and the window's OnShow / OnHide,
    -- set above, are the ones Tabs wraps).
    ns.Tabs.Install(frame, HEAD_H)

    -- QM-197: LAST, so the grip outranks every page Tabs just built (a page is
    -- anchored to the frame's own two edges and would otherwise eat the corner).
    Main.BuildGrip(px)

    -- QM-243: the window is the first surface of the fade. Stated here, once:
    -- ns.Fade attaches the OnEnter/OnLeave pair (the lift and the drop) and
    -- paints the saved value, so no handler in this file keeps an alpha.
    if ns.Fade and type(ns.Fade.Watch) == "function" then ns.Fade.Watch(frame) end

    frame:Hide()
    ns.EscClose("FacteurFrame")
    return frame
end

-- Part 1/6: keyboard (Ctrl+A) and the drag watcher.
function Main.BuildInput()
    if not InCombat() then
        pcall(frame.EnableKeyboard, frame, true)
        if frame.SetPropagateKeyboardInput then
            pcall(frame.SetPropagateKeyboardInput, frame, true)
        end
    end
    frame:SetScript("OnKeyDown", function(self, key)
        if not self:IsShown() then return end
        local getFocus = rawget(_G, "GetCurrentKeyBoardFocus")
        local kbFocus = type(getFocus) == "function" and getFocus() or nil
        local typing = kbFocus ~= nil
            or (filterBox and filterBox.HasFocus and filterBox:HasFocus())
            or (keepPrompt and keepPrompt:IsShown())
        local mine = (key == "A" or key == "a") and CtrlDown()
            and not ShiftDown() and not AltDown() and not typing
        if self.SetPropagateKeyboardInput and not InCombat() then
            pcall(self.SetPropagateKeyboardInput, self, not mine)
        end
        if mine then SelectAllVisible() end
    end)
    frame:SetScript("OnKeyUp", function(self)
        if self.SetPropagateKeyboardInput and not InCombat() then
            pcall(self.SetPropagateKeyboardInput, self, true)
        end
    end)

    -- QM-226: the watcher lives on UIParent, not under the window. A frame whose
    -- PARENT is hidden never ticks OnUpdate on this client, and the collapse
    -- mark -- the second subject this watcher promotes -- exists only while the
    -- window is down. Nothing else changes for a row: its own liveness test still
    -- reads `frame:IsShown()` (below), so a hidden window still kills a row drag.
    dragWatcher = CreateFrame("Frame", nil, rawget(_G, "UIParent") or frame)
    Main.dragWatcher = dragWatcher
    dragWatcher:Hide()
    dragWatcher:SetScript("OnUpdate", function()
        local pending = pendingDrag
        if not pending or not pressDown or pending ~= pressDown.row then
            dragWatcher:Hide()
            return
        end
        -- QM-226: ONE watcher, two subjects, the same 4 px rule. A row only
        -- drags inside a shown window and dies in combat; the floating collapse
        -- mark only exists while the window is DOWN, so its test is its own
        -- (`IsShown`) and combat does not stop a move of a plain button.
        local alive, begin_
        if pending.__isCollapseMark then
            alive = (type(pending.IsShown) ~= "function") or (pending:IsShown() and true or false)
            begin_ = Main.BeginCollapseDrag
        else
            alive = (frame and frame:IsShown()) and not InCombat()
            begin_ = BeginDrag
        end
        if not alive then
            CancelDrag()
            return
        end
        if MovedEnough(pressDown) then
            dragWatcher:Hide()
            begin_(pending)
        end
    end)

end

-- QM-119: ONE looks-changed hook, installed at load (Skin loads before Main in
-- the toc). It is keyed on the module field BuildHeader fills in, so the mark
-- that gets repainted is whatever the window built last -- never a stale
-- closure over a texture that a rebuild replaced. Nothing is created here and
-- the hook runs after every token has been rewritten, so the plate reads the
-- NEW accent, not the one Derive just read.
if type(ns.Skin) == "table" and type(ns.Skin.OnRefresh) == "function" then
    ns.Skin.OnRefresh(function()
        if type(Main.markPaint) == "function" then Main.markPaint() end
    end)
end

-- QM-191: the header's ghost buttons -- CLOSE and MINIMIZE -- come from ONE
-- builder. Two controls in the same band may differ in their MARK only, never
-- in size, ink ramp or press shift (the "one rule per band" rule): this row's
-- whole report history is drift, a mark sized or flagged differently from its
-- neighbour. `slot` 0 is the right-most button (the X, where it has always
-- sat); each further slot steps one button-width + GAP to the left, so the two
-- rects are disjoint by construction. The geometry (24x24, 8 in from the right
-- edge, 7 down) is the close button's own, in one place, so the two cannot
-- disagree about size, anchor or the 1 px press shift.
--
-- QM-227: the two controls differ in what is DRAWN, never in the button. The X
-- keeps its glyph; the MINIMIZE slot draws a RULE. An underscore is TEXT, and
-- its ink sits at the font's underscore position -- well below a capital's
-- optical centre -- so at the player's scale the pair read as misaligned
-- (QM-225 evidence, page-items.png). One button, one 24x24 rect, one hover /
-- press pair, one `__glyph` (the pins and the version chip read it).
--
-- THE OFFSET: the rule is drawn 1 PhysPx ABOVE the button's centre, which is
-- where a capital X's ink centre sits. A label is centred on its LINE BOX: the
-- cap's ink ends at the baseline and the descent under it is empty, so the ink
-- centre is ABOVE the box centre by roughly half the descent. MEASURED, not
-- guessed: on the emulated render (page-items.png, header ink centroids,
-- x 1586..1652) a centred rule sat 1.89 screen px BELOW the X's ink centroid --
-- the round-1 note ("0.18 px, ink below the box") had the wrong sign and was an
-- order of magnitude short. One PhysPx of lift moves the rule 1.9 px on that
-- screen (the evidence profile draws 1 UI unit as ~1.22 px) and lands it 0.10
-- px off the X's ink centroid. Skin.TextPx sizes the header font in physical
-- px, so the lift is one device-pixel number at every scale; ux2 [8b] pins it
-- at 0.64 and at 1.0. That pin is an ANCHOR identity, not an ink measurement --
-- the emulator draws WHITE8X8 as its magenta placeholder, so no sprite here can
-- certify the rule's own ink -- but it catches a dy drifting off the pair; the
-- ink alignment itself is the render centroid quoted here.
local HEADER_RULE_PHYS = 2        -- the rule's ink, in DEVICE pixels (1 is a hairline at 0.64)
local HEADER_RULE_MIN_PHYS = 8    -- its width floor in DEVICE pixels (see below)
local HEADER_RULE_LIFT_PHYS = 1   -- ink centre above the line box's centre, DEVICE px

function Main.HeaderButton(glyph, slot)
    local BTN, RIGHT, TOP, GAP = 24, 8, 7, 4
    local b = CreateFrame("Button", nil, frame)
    b:SetSize(BTN, BTN)
    b:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -(RIGHT + (slot or 0) * (BTN + GAP)), -TOP)
    local hl = b:CreateTexture(nil, "HIGHLIGHT")
    hl:SetTexture(WHITE8X8)
    ns.PaintTex(hl, C.hover)
    hl:SetAllPoints(b)
    b.__glyph = glyph
    -- ONE mark per control: a glyph string on the X, a rule texture on MINIMIZE.
    -- Hover and press read whichever this button has, so the band's behaviour
    -- (brighten on hover, 1 unit down on press) cannot drift between the two.
    local function Paint(col)
        if b.label then ns.PaintText(b.label, col) end
        if b.rule then ns.PaintTex(b.rule, col) end
    end
    local function Shift(dy)
        if b.label then b.label:SetPoint("CENTER", b, "CENTER", 0, dy) end
        if b.rule then b.rule:SetPoint("CENTER", b, "CENTER", 0, (b.__ruleLift or 0) + dy) end
    end
    if slot == 1 then
        -- ~half the button, floored at 8 device px: half of 24 UI units is only
        -- 7.7 device px at the player's 0.64, and a mark thinner than the X's
        -- own stroke reads as a smudge rather than a control.
        local wide = math.max(BTN / 2, Main.PhysPx(HEADER_RULE_MIN_PHYS))
        local rule = b:CreateTexture(nil, "OVERLAY")
        rule:SetTexture(WHITE8X8)
        rule:SetSize(wide, Main.PhysPx(HEADER_RULE_PHYS))
        b.__ruleLift = Main.PhysPx(HEADER_RULE_LIFT_PHYS)
        rule:SetPoint("CENTER", b, "CENTER", 0, b.__ruleLift)
        b.rule = rule
    else
        b.label = Main.Px(ns.FontString(b, nil, "OVERLAY", "GameFontNormal"), "header")
        b.label:SetPoint("CENTER", b, "CENTER", 0, 0)
        b.label:SetText(glyph)
        Shadow(b.label)
    end
    Paint(C.textDim)
    b:SetScript("OnEnter", function() Paint(C.text) end)
    b:SetScript("OnLeave", function() Paint(C.textDim) end)
    b:SetScript("OnMouseDown", function() Shift(-1) end)
    b:SetScript("OnMouseUp", function() Shift(0) end)
    return b
end

-- QM-191: MINIMIZE collapses the window, and QM-211 makes the collapse point a
-- FLOATING MARK at the window's own top-left (the minimap ring stays a SECOND
-- restore point). `Main.minimized` is session VIEW state, not a SavedVariable:
-- it marks the next hide as a COLLAPSE (the selection survives) rather than a
-- close, and OnShow clears it. In combat the hide is queued on the boot frame's
-- PLAYER_REGEN_ENABLED -- a click that silently does nothing is
-- indistinguishable from a broken button, so it also says what it did. The mark
-- appears only when the collapse ACTUALLY happens, never on the queued click.
function Main.Minimize()
    if not frame or not frame:IsShown() then return end
    if InCombat() then
        Main.minimizePending = true
        ns.Print("the window minimizes when combat ends")
        return
    end
    Main.minimizePending = false
    Main.minimized = true
    frame:Hide()
    -- AFTER the Hide: the window's own OnHide must not be able to take it back
    -- down (a collapse is the one hide that keeps a mark on screen).
    Main.ShowCollapse()
end

-- QM-211: the collapse mark -- the window's own badge, floating where the
-- window was. Built ONCE with the window (never per collapse) and parented to
-- UIParent: as a child of the window the window's own Hide would take it down
-- with it, which is exactly the state it exists to outlive. It is a plain
-- Button -- no secure attributes, nothing combat-protected.
--
-- QM-226: it is DRAGGABLE and its spot is REMEMBERED. The press model is the
-- rows' own -- pressDown/pendingDrag/suppressClick, MovedEnough and the single
-- DRAG_PX=4 rule above, and the one dragWatcher -- so a nudge under 4 px is a
-- click and a move over it is a drag, at any UI scale, with no second threshold
-- anywhere. A drag moves the MARK (the client's own StartMoving, no OnUpdate
-- polling) and never the window; the drop writes ONE key, `ns.db.collapsePos`,
-- a bare PanelPos record (Core owns the shape, the corner list and the offset
-- range); the next show puts the mark back there, CLAMPED inside the screen, so
-- a resolution change cannot lose it. A settled drag sets suppressClick, so the
-- release can never also fire the restore.
--
-- Its DEFAULT place is still QM-211's: the window's place, anchored to
-- `frame`'s TOPLEFT at the badge's own rect (BuildHeader's `headerMarkPose`
-- records the badge it actually drew, so this reads the mark instead of keeping
-- a second copy of the header's arithmetic). With no saved spot the geometry is
-- byte for byte what shipped in QM-211.
--
-- It never shares the screen with the row drag `ghost`: the ghost lives only
-- while the window is up and the mark only while it is down, so the TOOLTIP
-- strata and this button's DIALOG level never have to be ordered against each
-- other.
--
-- The art is the minimap button's own texture: UI/Minimap.lua exports the path
-- as `ns.MinimapIcon`, so the two marks can never drift apart.
Main.COLLAPSE_KEY = "collapsePos"

--- The mark's edge in UI units: what it was drawn at, never re-derived from a
--- constant (a rebuild at another uiScale keeps answering the live number).
function Main.CollapseSize()
    local b = Main.collapseButton
    local w = b and type(b.GetWidth) == "function" and b:GetWidth() or nil
    w = tonumber(w)
    if w and w > 0 then return w end
    return math.ceil(Main.PhysPx(COLLAPSE_PHYS) - 1e-9)
end

--- The screen in UI units -- UIParent's own rect, the same units SetPoint takes
--- (so a saved spot needs no device-pixel arithmetic). 0,0 when the client
--- answers nothing: a "no geometry yet" answer, never a guess.
function Main.CollapseScreen()
    local p = rawget(_G, "UIParent")
    local w, h = 0, 0
    if p and type(p.GetWidth) == "function" then
        local okW, vw = pcall(p.GetWidth, p)
        local okH, vh = pcall(p.GetHeight, p)
        w = okW and tonumber(vw) or 0
        h = okH and tonumber(vh) or 0
    end
    return w or 0, h or 0
end

--- QM-211's anchor, unchanged: the header badge's centre, read off the pose
--- BuildHeader recorded (`bx` is UI units from the window's left edge, `by` is
--- negative going down from its top edge).
function Main.CollapseAnchor()
    local pose = Main.headerMarkPose
    local markPx = tonumber(pose and pose.px) or math.ceil(Main.PhysPx(MARK_PHYS) - 1e-9)
    local bx = (tonumber(pose and pose.left) or 16) + markPx / 2
    local by = (tonumber(pose and pose.top) or -(HEAD_H / 2)) - markPx / 2
    return bx, by
end

--- QM-226: a saved spot pulled back inside the screen. `point` names the anchor
--- on the mark AND on UIParent (the PanelPos rule), so the clamp runs on the
--- rect that pair produces -- left/bottom into the screen, then inverted back to
--- the SAME corner, so a saved corner keeps growing inward. Returns
--- point, x, y, moved; `moved` says the clamp fired, and nil says the arguments
--- are not a layout (no screen, no size, an unknown corner) -- the caller then
--- falls back to QM-211's anchor instead of placing the mark off screen.
function Main.ClampCollapsePos(point, x, y, w, h, sw, sh)
    if type(point) ~= "string" or point == "" then return nil end
    x, y, w, h, sw, sh = tonumber(x), tonumber(y), tonumber(w), tonumber(h),
        tonumber(sw), tonumber(sh)
    if not (x and y and w and h and sw and sh) then return nil end
    if not (w > 0 and h > 0 and sw > 0 and sh > 0) then return nil end
    local hasL, hasR = point:find("LEFT", 1, true) ~= nil, point:find("RIGHT", 1, true) ~= nil
    local hasB, hasT = point:find("BOTTOM", 1, true) ~= nil, point:find("TOP", 1, true) ~= nil
    local freeW, freeH = sw - w, sh - h
    if freeW < 0 then freeW = 0 end
    if freeH < 0 then freeH = 0 end
    local left, bottom
    if hasL then left = x elseif hasR then left = freeW + x else left = freeW / 2 + x end
    if hasB then bottom = y elseif hasT then bottom = freeH + y else bottom = freeH / 2 + y end
    local cl = math.min(math.max(left, 0), freeW)
    local cb = math.min(math.max(bottom, 0), freeH)
    local moved = (cl ~= left) or (cb ~= bottom)
    local nx, ny
    if hasL then nx = cl elseif hasR then nx = cl - freeW else nx = cl - freeW / 2 end
    if hasB then ny = cb elseif hasT then ny = cb - freeH else ny = cb - freeH / 2 end
    return point, nx, ny, moved
end

--- QM-226: the anchor a mark parked at (left, bottom) is remembered as -- QM-139's
--- nearest-corner rule, the one PanelPos.Park uses, stated on a rect so a DROP
--- (which only has a cursor) can use it too: the nearest horizontal and vertical
--- screen edges name the corner, and a wider/taller draw grows inward from it.
function Main.CollapseRecordAt(left, bottom, w, h, sw, sh)
    left, bottom, w, h, sw, sh = tonumber(left) or 0, tonumber(bottom) or 0,
        tonumber(w) or 0, tonumber(h) or 0, tonumber(sw) or 0, tonumber(sh) or 0
    local right = (sw - (left + w)) < left
    local top = (sh - (bottom + h)) < bottom
    local point = (top and "TOP" or "BOTTOM") .. (right and "RIGHT" or "LEFT")
    local x = right and ((left + w) - sw) or left
    local y = top and ((bottom + h) - sh) or bottom
    return point, x, y
end

--- QM-226: put the mark where it belongs -- the saved spot (validated by Core,
--- clamped here) when there is one, else QM-211's window-corner anchor. Returns
--- TRUE plus the record actually used, or FALSE plus why. Never raises: a save
--- that is not a layout is a no-op with a reason, and the fallback anchor is
--- always available.
function Main.PlaceCollapse(b)
    b = b or Main.collapseButton
    if type(b) ~= "table" or type(b.SetPoint) ~= "function" then
        return false, "no mark to place"
    end
    if type(b.ClearAllPoints) == "function" then b:ClearAllPoints() end
    local pos = ns.PanelPos
    local rec
    if type(pos) == "table" and type(pos.ReadAt) == "function" then
        rec = pos.ReadAt(Main.COLLAPSE_KEY)
    end
    if type(rec) == "table" then
        local size = Main.CollapseSize()
        local sw, sh = Main.CollapseScreen()
        local point, x, y, moved = Main.ClampCollapsePos(rec.point, rec.x, rec.y, size, size, sw, sh)
        if point then
            b:SetPoint(point, _G.UIParent, point, x, y)
            Main.collapseClamped = moved and { point = point, x = x, y = y } or nil
            return true, { point = point, x = x, y = y }
        end
    end
    local bx, by = Main.CollapseAnchor()
    b:SetPoint("CENTER", frame, "TOPLEFT", bx, by)
    Main.collapseClamped = nil
    return true, nil
end

--- QM-226: the drop remembers the spot -- ONE write per drop, never per frame.
--- A value Core refuses (an unknown corner, a corrupt offset) is not written,
--- so a bad record can never replace a good one.
function Main.SaveCollapse(point, x, y)
    local pos = ns.PanelPos
    if type(pos) ~= "table" or type(pos.WriteAt) ~= "function" then return nil end
    return pos.WriteAt(Main.COLLAPSE_KEY, point, x, y)
end

--- The drag half of QM-226: the press crossed DRAG_PX, so the mark is the thing
--- that moves. The rows' engine is not running (the window is hidden), so this
--- settles that state here and hands the follow to the client's own StartMoving
--- -- no OnUpdate, no cursor polling. suppressClick is set so the release can
--- never also restore the window.
function Main.BeginCollapseDrag(b)
    b = b or Main.collapseButton
    if type(b) ~= "table" then return false end
    pendingDrag, pressDown = nil, nil
    if dragWatcher then dragWatcher:Hide() end
    collapseDragging = true
    suppressClick = true
    if GameTooltip then GameTooltip:Hide() end
    if type(b.StartMoving) == "function" then pcall(b.StartMoving, b) end
    return true
end

--- The drop: stop the move, convert where the CURSOR is into a PanelPos record
--- (centre-on-cursor -> QM-139's nearest corner), clamp it, save it, and anchor
--- the mark on that corner so the live frame and the save are one answer. Called
--- from whichever of OnDragStop/OnMouseUp the engine delivers first; the second
--- finds `collapseDragging` cleared and does nothing.
function Main.FinishCollapseDrag(b)
    b = b or Main.collapseButton
    if type(b) ~= "table" then return false end
    local was = collapseDragging
    collapseDragging = false
    pendingDrag, pressDown = nil, nil
    if dragWatcher then dragWatcher:Hide() end
    if type(b.StopMovingOrSizing) == "function" then pcall(b.StopMovingOrSizing, b) end
    if not was then return false end
    suppressClick = true                    -- a drop is never the restore click
    local size = Main.CollapseSize()
    local sw, sh = Main.CollapseScreen()
    if not (sw > 0 and sh > 0) then return false end   -- no screen: nothing to save against
    local cx, cy = CursorPos(_G.UIParent)
    local point, x, y = Main.CollapseRecordAt(cx - size / 2, cy - size / 2, size, size, sw, sh)
    local cp, nx, ny, moved = Main.ClampCollapsePos(point, x, y, size, size, sw, sh)
    if cp then point, x, y = cp, nx, ny end
    Main.collapseClamped = moved and { point = point, x = x, y = y } or nil
    Main.SaveCollapse(point, x, y)
    if type(b.ClearAllPoints) == "function" then b:ClearAllPoints() end
    b:SetPoint(point, _G.UIParent, point, x, y)
    return true
end

function Main.BuildCollapseButton()
    if Main.collapseButton then return Main.collapseButton end
    local size = math.ceil(Main.PhysPx(COLLAPSE_PHYS) - 1e-9)
    local b = CreateFrame("Button", "FacteurCollapseButton", UIParent)
    b:SetSize(size, size)
    b:SetFrameStrata("DIALOG")
    local winLevel = 1
    if frame and type(frame.GetFrameLevel) == "function" then
        winLevel = tonumber(frame:GetFrameLevel()) or 1
    end
    b:SetFrameLevel(winLevel + COLLAPSE_LEVEL)
    b:RegisterForClicks("AnyUp")
    -- QM-226: draggable. `RegisterForDrag` + `SetMovable` are the client's own
    -- move engine (StartMoving follows the cursor with no Lua per frame); the
    -- 4 px rule above decides whether the engine's OnDragStart means "drag" or
    -- "click in the making". SetClampedToScreen is the second belt under the
    -- arithmetic clamp -- the client's own pull-back on a resolution change.
    if type(b.RegisterForDrag) == "function" then b:RegisterForDrag("LeftButton") end
    if type(b.SetMovable) == "function" then b:SetMovable(true) end
    if type(b.SetClampedToScreen) == "function" then b:SetClampedToScreen(true) end
    b.__isCollapseMark = true
    -- QM-243: the mark is a TARGET, not a window -- it never wears the fade. It
    -- is parented to UIParent (below), so the window's alpha cannot reach it
    -- either; the call is stated so a future reparent cannot fade a 32 px hit
    -- area down to nothing.
    if type(b.SetAlpha) == "function" then b:SetAlpha(1) end

    local icon = b:CreateTexture(nil, "ARTWORK")
    -- QM-229: the MASTER, drawn at the button's own 32 device px -- the 128
    -- source has pixels to spare, so this is a downscale, never the old upscale
    -- of the 32px icon that read as "very pixelized" collapsed.
    icon:SetTexture(ns.MarkIcon or ns.MinimapIcon)
    icon:SetSize(size, size)
    icon:SetPoint("CENTER", b, "CENTER", 0, 0)
    b.icon = icon

    local hl = b:CreateTexture(nil, "HIGHLIGHT")
    hl:SetTexture(WHITE8X8)
    ns.PaintTex(hl, C.hover)
    hl:SetAllPoints(b)

    -- QM-211's place, through the ONE helper (Main.CollapseAnchor), so the
    -- build and a QM-226 reset-to-no-save can never disagree about the numbers.
    local bx, by = Main.CollapseAnchor()
    b:SetPoint("CENTER", frame, "TOPLEFT", bx, by)

    b:SetScript("OnMouseDown", function(self, button)
        if button ~= "LeftButton" then return end
        local x, y = RawCursor()
        pressDown = { row = self, x = x, y = y }
        suppressClick = false
        collapseDragging = false
    end)

    -- The rows' rule, on a button: under DRAG_PX this is still a click in the
    -- making (wait for the cursor on the shared watcher, or for the release); at
    -- DRAG_PX and beyond the MARK is what moves.
    b:SetScript("OnDragStart", function(self)
        if pressDown and pressDown.row == self and not MovedEnough(pressDown) then
            pendingDrag = self
            if dragWatcher then dragWatcher:Show() end
            return
        end
        Main.BeginCollapseDrag(self)
    end)
    b:SetScript("OnDragStop", function(self) Main.FinishCollapseDrag(self) end)

    -- The engine may deliver OnMouseUp before or after OnDragStop; whichever
    -- comes first settles the press, the other one finds nothing to do.
    b:SetScript("OnMouseUp", function(self, button)
        if button ~= "LeftButton" then return end
        if collapseDragging then Main.FinishCollapseDrag(self) return end
        -- never reached 4 px: a click, and OnClick is the ONE restore path
        if pendingDrag == self then pendingDrag = nil end
        if pressDown and pressDown.row == self then pressDown = nil end
        if dragWatcher then dragWatcher:Hide() end
    end)

    b:SetScript("OnClick", function(_, mouseButton)
        -- QM-226: a settled drag already spent this press -- the release is the
        -- drop, never the restore.
        if suppressClick then suppressClick = false return end
        if mouseButton == "RightButton" then
            if ns.Settings and ns.Settings.Open then ns.Settings:Open() end
        else
            Main:Toggle()
        end
    end)

    -- The ring's own shape, one line re-worded for the one action that differs
    -- (the ring opens the bag verdicts; this mark reopens the window it came
    -- from) and QM-226's drag line added to it.
    b:SetScript("OnEnter", function(self)
        if not GameTooltip then return end
        GameTooltip:SetOwner(self, "ANCHOR_LEFT")
        GameTooltip:AddLine("Facteur")
        GameTooltip:AddLine("Click: open", 0.8, 0.8, 0.8)
        GameTooltip:AddLine("Drag: move the mark", 0.8, 0.8, 0.8)
        GameTooltip:AddLine("Right-click: settings", 0.8, 0.8, 0.8)
        GameTooltip:Show()
    end)
    b:SetScript("OnLeave", function()
        if GameTooltip then GameTooltip:Hide() end
    end)

    -- Built hidden: /reload can land the window already up, and a mark on
    -- screen while the window is would be an orphan.
    b:Hide()
    Main.collapseButton = b
    return b
end

-- Shown only while the window is DOWN: Minimize shows it after the Hide, and
-- every OnShow path (this window's own Show, the ring, /fac, the mailbox)
-- hides it -- so it is never visible while the window is.
-- QM-226: the show is also where the spot is applied -- the saved record when
-- there is one (clamped on screen), else QM-211's window corner -- so a /reload
-- or a resolution change lands the mark where the player parked it.
function Main.ShowCollapse()
    local b = Main.collapseButton
    if not b then return end
    Main.PlaceCollapse(b)
    b:Show()
end

function Main.HideCollapse()
    local b = Main.collapseButton
    if b and b:IsShown() then b:Hide() end
end

-- Part 2/6: close + minimize buttons, title, hint line and summary bar.
function Main.BuildHeader()
    -- Close button (top right, flat ghost button); MINIMIZE sits one slot to its
    -- left, built by the same helper so the band's text rule holds (QM-191).
    local close = Main.HeaderButton("X", 0)
    close:SetScript("OnClick", function() frame:Hide() end)
    local minimize = Main.HeaderButton("_", 1)
    minimize:SetScript("OnClick", function() Main.Minimize() end)

    -- QM-059 + QM-064: the title band starts with the addon's BADGE, top left,
    -- sized in PHYSICAL pixels -- never a 16 UI-unit draw, which is 10 px of
    -- nothing at uiScale 0.64. `markPx` is that same number as UI units (what
    -- SetSize/SetPoint want), ceil'd so the snapped quad never lands under 16
    -- device px.
    -- QM-069: centred in the BAND, not in the frame. Skin.HeaderBar insets the
    -- band by one physical pixel on every side (`px`), so the band's own centre
    -- sits px/2 below the frame's midline -- 0.78 UI units at uiScale 0.64, half
    -- a device pixel at every scale, and it makes the two margins equal
    -- (at 0.64: -7.28 .. -32.28 in a -1.56 .. -38 band). Anchored by CENTRE,
    -- because that is what "vertically centred" means: QM-064 shipped a TOPLEFT
    -- anchor fed the centre formula, so the quad's TOP edge sat on the midline
    -- and its bottom (0.64: -56.5) cleared the band into the tab strip -- the
    -- player's "the logo is still not showing up in the header".
    local bandPx = Pixel(frame)
    local markY = -(HEAD_H / 2) - bandPx / 2
    local markPx = math.ceil(Main.PhysPx(MARK_PHYS) - 1e-9)
    -- QM-075: a HOST frame, six levels above the window, inset to the header
    -- band (the rect Skin.HeaderBar drew: one physical pixel in on every side).
    -- The mark is a Texture, and a texture on the window's own ARTWORK layer is
    -- under every child a skin installs one level up -- which is exactly what
    -- the player kept reporting. Insetting to the band (not the whole window)
    -- keeps the surface above the UI small and says what it is for.
    local markHost = CreateFrame("Frame", nil, frame)
    markHost:SetPoint("TOPLEFT", frame, "TOPLEFT", bandPx, -bandPx)
    markHost:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -bandPx, -bandPx)
    markHost:SetHeight(HEAD_H - bandPx)
    local frameLevel = (type(frame.GetFrameLevel) == "function" and frame:GetFrameLevel()) or 1
    markHost:SetFrameLevel(frameLevel + MARK_HOST_LEVEL)
    -- MANDATORY: a band-sized host above everything that took the mouse would
    -- swallow every click on the title band -- the window's drag lives there.
    markHost:EnableMouse(false)
    local hostLevel = (type(markHost.GetFrameLevel) == "function" and markHost:GetFrameLevel())
        or (frameLevel + MARK_HOST_LEVEL)
    local mark = markHost:CreateTexture("FacteurHeaderMark", "OVERLAY", nil, MARK_SUBLEVEL)
    -- QM-229: the badge is the addon's MARK ART now -- the 128px master the
    -- player picked (slab F, white ink on transparent), drawn 1:1 from that
    -- source at ~16 device px. It used to be a solid accent plate with a serif
    -- "F" FontString on top, which is what the player called "very ugly"; the
    -- plate and the glyph are retired, and so is the accent repaint that used to
    -- recolour the plate (a white-ink mark has nothing to recolour).
    -- ONE path, exported by UI/Minimap.lua with the minimap icon, so the header
    -- badge and the collapsed mark can never point at different art.
    local markPath = ns.MarkIcon or "Interface\\AddOns\\Facteur\\Media\\FacteurIcon128"
    mark:SetTexture(markPath)
    mark:SetSize(markPx, markPx)
    -- anchored to the WINDOW, not the host: window coordinates, unchanged maths
    mark:SetPoint("CENTER", frame, "TOPLEFT", 16 + markPx / 2, markY)
    mark.__name = "FacteurHeaderMark"
    Main.headerMarkPose = {
        left = 16, top = markY + markPx / 2, px = markPx,
        layer = "OVERLAY", sublevel = MARK_SUBLEVEL,
        hostLevel = hostLevel, frameLevel = frameLevel, mouse = false,
        bandTop = -bandPx, bandHeight = HEAD_H - bandPx,
        art = markPath,
    }
    -- QM-229: the one paint left. A theme change no longer recolours the badge
    -- (the art carries its own ink), but the function stays because the theme
    -- watcher calls it and a texture that is not re-stated white could inherit a
    -- stale vertex colour after a skin pass.
    local function PaintMark()
        ns.PaintTex(mark, { 1, 1, 1, 1 })
    end
    PaintMark()
    Main.markPaint = PaintMark
    Main.headerMarkHost = markHost
    Main.headerMark = mark

    -- QM-013: the version chip sits on the title band, left of the MINIMIZE
    -- button; it never takes a click, so a drag on the band still moves the
    -- window. QM-218: it is anchored to MINIMIZE, not to the close box -- QM-191
    -- put MINIMIZE one slot left of X and the chip, still anchored to X's own
    -- LEFT edge, covered its glyph.
    local chip
    if ns.Skin then chip = ns.Skin.VersionChip(frame, minimize) end

    -- The title starts after the mark (its own width + a 6 px gap): the band
    -- reads [badge] Facteur, never mark-over-text, at ANY ui scale.
    titleFS = Main.Px(ns.FontString(frame, "FacteurTitle", "OVERLAY", "GameFontHighlightLarge"), "title")
    titleFS:SetPoint("LEFT", frame, "TOPLEFT", 16 + markPx + 6, -HEAD_H / 2)
    -- QM-218: the title's right edge stops at the FIRST control it would cross
    -- (the chip when it exists, MINIMIZE otherwise), so it can never run under
    -- the band's buttons.
    titleFS:SetPoint("RIGHT", chip or minimize, "LEFT", -8, 0)
    titleFS:SetJustifyH("LEFT")
    titleFS:SetWordWrap(false)
    ns.PaintText(titleFS, C.text)
    Shadow(titleFS)
    titleFS:SetText("Facteur")

    -- QM-247: the row hint belongs to the items page (it describes the rows, and
    -- the pages used to hide it only because they are opaque).
    hintFS = Main.Px(ns.FontString(Main.itemsPage, nil, "OVERLAY", "GameFontNormalSmall"), "meta")
    hintFS:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", 16, Main.Lift() + 9)
    hintFS:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -16, Main.Lift() + 9)
    hintFS:SetJustifyH("LEFT")
    hintFS:SetWordWrap(false)
    hintFS:SetText("Click a row to select " .. DOT .. " shift = range " .. DOT .. " drag onto a group to move")
    ns.PaintText(hintFS, C.textMuted)
    Shadow(hintFS)

    -- Summary bar: one live line under the title (written by Render).
    -- QM-247: parented to the ITEMS page -- it reports the items list's counts, so
    -- it belongs to that page and must hide with it (it was drawn on the window
    -- itself and showed through every other tab at any fade below 100 %).
    summaryFS = Main.Px(ns.FontString(Main.itemsPage, "FacteurSummary", "OVERLAY", "GameFontNormalSmall"), "meta")
    summaryFS:SetPoint("TOPLEFT", frame, "TOPLEFT", 16, -(HEAD_H + ns.Tabs.H + 7))
    summaryFS:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -16, -(HEAD_H + ns.Tabs.H + 7))
    summaryFS:SetHeight(SUM_H - 8)
    summaryFS:SetJustifyH("LEFT")
    summaryFS:SetWordWrap(false)
    summaryFS:SetNonSpaceWrap(false)
    ns.PaintText(summaryFS, C.textDim)
    Shadow(summaryFS)
    summaryFS:SetText("")

end

-- Part 3/6: the filter row (name box + mute chips).
function Main.BuildFilterRow(px)
    -- Filter row: one name box (live, no Enter needed) + five chips that mute a
    -- group. Muting dims a verdict and files it under "Muted"; it never hides.
    local filterTop = -(HEAD_H + ns.Tabs.H + SUM_H + 4)
    -- QM-247: the filter row is items content -- parented to the items page so it
    -- hides with it (it used to sit on the window under an opaque page).
    filterBox = CreateFrame("EditBox", "FacteurFilterBox", Main.itemsPage)
    filterBox:SetSize(180, 22)
    filterBox:SetPoint("TOPLEFT", frame, "TOPLEFT", 16, filterTop)
    filterBox:SetAutoFocus(false)
    filterBox:SetMaxLetters(40)
    filterBox:SetFontObject(_G.GameFontHighlightSmall or "GameFontHighlightSmall")
    -- QM-061: an EditBox is a font instance too -- the text the player types
    -- clips at the same fractional scale, so it takes the body size in
    -- physical pixels.
    Main.Px(filterBox, "body")
    filterBox:SetTextInsets(6, 6, 0, 0)
    local fbBg = Solid(filterBox, "BACKGROUND", -4, C.footer)
    fbBg:SetAllPoints(filterBox)
    AddBorder(filterBox, C.borderControl, px)

    filterHint = Main.Px(ns.FontString(filterBox, nil, "OVERLAY", "GameFontNormalSmall"), "meta")
    filterHint:SetPoint("LEFT", filterBox, "LEFT", 6, 0)
    ns.PaintText(filterHint, C.textMuted)
    filterHint:SetText("filter by name")

    local function SyncFilterHint()
        local empty = (filterBox:GetText() or "") == ""
        if empty and not filterBox:HasFocus() then filterHint:Show() else filterHint:Hide() end
    end
    filterBox:SetScript("OnTextChanged", function(self)
        local text = (self:GetText() or ""):lower():match("^%s*(.-)%s*$")
        SyncFilterHint()
        if text ~= filterText then
            filterText = text
            Render()
        end
    end)
    filterBox:SetScript("OnEditFocusGained", SyncFilterHint)
    filterBox:SetScript("OnEditFocusLost", SyncFilterHint)
    filterBox:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
    filterBox:SetScript("OnEnterPressed", function(self) self:ClearFocus() end)

    local function PaintFilterChips()
        for _, v in ipairs(CycleList()) do
            local chip = filterChips[v]
            if chip then
                -- QM-256: the chip is a ROUTE, so its state is the route's --
                -- muting STAY dims both the keep and the look rows.
                local on = Main.MutedRoute(v)
                chip:SetAlpha(on and 0.35 or 1)
                -- QM-013: a muted chip keeps its verdict colour and gains a
                -- hairline accent box, so "muted" reads as a state, not decay.
                if ns.Skin then ns.Skin.ChipActive(chip, on) end
            end
        end
    end
    local prev
    for _, v in ipairs(CycleList()) do
        local chip = MakeChip(Main.itemsPage, "Button", "FacteurChip" .. v)
        if prev then
            chip:SetPoint("LEFT", prev, "RIGHT", 4, 0)
        else
            chip:SetPoint("LEFT", filterBox, "RIGHT", 12, 0)
        end
        PaintChip(chip, v)
        chip:SetScript("OnClick", function()
            -- QM-256: one chip, one route -- the click toggles every verdict the
            -- route covers, or the mute would hide half of its own word.
            local on = not Main.MutedRoute(v)
            for _, vv in ipairs(Main.ROUTE_VERDICTS[Main.RouteOf(v)] or { v }) do
                if on then mutedVerdict[vv] = true else mutedVerdict[vv] = nil end
            end
            PaintFilterChips()
            -- Re-analyse the scan already in hand: a mute moves rows between
            -- sections, and the summary bar and the Fill-mail button read the
            -- counts, so a bare Render() kept advertising the pre-mute numbers for
            -- a section that is no longer drawn (0.19.5).
            local lastRows = Judge and Judge.last and Judge.last.rows
            if type(lastRows) == "table" then data = Analyze(lastRows) end
            Render()
        end)
        ChipTip(chip, { ("%s: click to mute"):format(TAG[v]),
            "Muted rows are dimmed and listed under Muted - never hidden." })
        filterChips[v] = chip
        prev = chip
    end
    PaintFilterChips()
    Main.filterChips = filterChips

end

-- Part 4/6: the scrolling list and its empty-state text.
function Main.BuildList()
    -- QM-247: the list is items content, parented to the items page.
    scroll = CreateFrame("ScrollFrame", "FacteurScrollFrame", Main.itemsPage, "UIPanelScrollFrameTemplate")
    scroll:SetPoint("TOPLEFT", frame, "TOPLEFT", 8, -LIST_TOP)
    scroll:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -20, Main.Lift() + 26)
    scroll:EnableMouseWheel(true)
    scroll:SetScript("OnMouseWheel", function(self, delta)
        local current = self:GetVerticalScroll() or 0
        local top = self:GetVerticalScrollRange() or 0
        local target = current - delta * (Main.RowBox()) * 2   -- QM-095: the derived row height
        if target < 0 then target = 0 end
        if target > top then target = top end
        self:SetVerticalScroll(target)
    end)

    content = CreateFrame("Frame", "FacteurScrollContent", scroll)
    content:SetSize(L.content, 100)
    scroll:SetScrollChild(content)
    pcall(StyleScrollBar, scroll)

    -- Empty states live in the content area (Render writes them).
    emptyFS = Main.Px(ns.FontString(content, "FacteurEmpty", "OVERLAY", "GameFontNormal"), "header")
    emptyFS:SetPoint("TOP", content, "TOP", 0, -36)
    emptyFS:SetWidth(L.content - 60)
    emptyFS:SetJustifyH("CENTER")
    ns.PaintText(emptyFS, C.textDim)
    Shadow(emptyFS)
    emptyFS:SetText("")
    emptyFS:Hide()

end

-- Part 5/6: the bulk action bar (QM-009).
function Main.BuildBulkBar(px)
    -- Bulk action bar: appears above the footer buttons when >= 1 item is selected.
    bulkBar = CreateFrame("Frame", "FacteurBulkBar", Main.itemsPage)
    bulkBar:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", px, Main.Lift())
    bulkBar:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -px, Main.Lift())
    bulkBar:SetHeight(BULK_H)

    local bulkBg = Solid(bulkBar, "BACKGROUND", -5, C.panel)
    bulkBg:SetAllPoints(bulkBar)
    local bulkDiv = Solid(bulkBar, "BORDER", 6, C.border)
    bulkDiv:SetPoint("TOPLEFT", bulkBar, "TOPLEFT", 0, 0)
    bulkDiv:SetPoint("TOPRIGHT", bulkBar, "TOPRIGHT", 0, 0)
    bulkDiv:SetHeight(px)

    bulkLabel = Main.Px(ns.FontString(bulkBar, nil, "OVERLAY", "GameFontNormalSmall"), "meta")
    bulkLabel:SetPoint("LEFT", bulkBar, "LEFT", 16, 0)
    bulkLabel:SetWidth(90)
    bulkLabel:SetJustifyH("LEFT")
    bulkLabel:SetWordWrap(false)
    ns.PaintText(bulkLabel, C.textDim)
    Shadow(bulkLabel)
    bulkLabel:SetText("0 selected ->")

    local function MakeBulk(labelText, width, verdict, tipLine, handler)
        local b = CreateFrame("Button", nil, bulkBar)
        b:SetSize(width, 22)
        b.__verdict = verdict
        if verdict then b.__isBulkButton = true end

        local bBg = Solid(b, "BACKGROUND", -4, C.panelAlt)
        bBg:SetAllPoints(b)
        AddBorder(b, C.borderControl, px)

        local bHL = b:CreateTexture(nil, "HIGHLIGHT")
        bHL:SetTexture(WHITE8X8)
        ns.PaintTex(bHL, C.hover)
        bHL:SetAllPoints(b)

        b.label = Main.Px(ns.FontString(b, nil, "OVERLAY", "GameFontNormalSmall"), "body")
        b.label:SetPoint("CENTER", b, "CENTER", 0, 0)
        b.label:SetWidth(width - 8)
        b.label:SetJustifyH("CENTER")
        b.label:SetWordWrap(false)
        ns.PaintText(b.label, C.text)
        Shadow(b.label)
        b.label:SetText(labelText)

        b:SetScript("OnClick", function(self)
            if InCombat() or (self.IsEnabled and not self:IsEnabled()) then return end
            handler(self)
        end)
        b:SetScript("OnEnter", function(self)
            if not GameTooltip then return end
            GameTooltip:SetOwner(self, "ANCHOR_TOP")
            GameTooltip:AddLine(labelText, C.text[1], C.text[2], C.text[3])
            if self.__disabledReason then
                GameTooltip:AddLine(self.__disabledReason, ns.Shade(C.textMuted))
            elseif tipLine then
                GameTooltip:AddLine(tipLine, ns.Shade(C.textDim))
            end
            GameTooltip:Show()
        end)
        b:SetScript("OnLeave", function()
            if GameTooltip then GameTooltip:Hide() end
        end)
        bulkButtons[#bulkButtons + 1] = b
        return b
    end

    -- QM-256: the bar writes the same four routes the chips do -- Stay, Bank to
    -- (the destination menu), Sell (the AH pile), Vendor, Clear. The old "Look"
    -- button is gone: STAY is the "nothing happens" write, and a second control
    -- that wrote the same visible word is the duplicate this card removes.
    local bKeep = MakeBulk("Stay", 52, "keep", "Keep selected items here", function()
        HideMenu()
        ns.ApplyVerdict(SelectedIDs(), "keep")
    end)
    bKeep:SetPoint("LEFT", bulkLabel, "RIGHT", 6, 0)

    bulkMailBtn = MakeBulk("Bank to v", 80, "mail", "Mail selected items to a configured toon", function()
        if bulkMailMenu and bulkMailMenu:IsShown() then
            HideBulkMailMenu()
        else
            OpenBulkMailMenu()
        end
    end)
    bulkMailBtn:SetPoint("LEFT", bKeep, "RIGHT", 6, 0)

    local bAH = MakeBulk("Sell", 42, "auction", "Send selected items to the Auction House section", function()
        HideMenu()
        ns.ApplyVerdict(SelectedIDs(), "auction")
    end)
    bAH:SetPoint("LEFT", bulkMailBtn, "RIGHT", 6, 0)

    local bVendor = MakeBulk("Vendor", 62, "vendor", "Mark selected items to vendor", function()
        HideMenu()
        ns.ApplyVerdict(SelectedIDs(), "vendor")
    end)
    bVendor:SetPoint("LEFT", bAH, "RIGHT", 6, 0)

    local bClear = MakeBulk("Clear", 52, nil, "Clear selection", function()
        HideMenu()
        Main.ClearSelection()
    end)
    bClear:SetPoint("RIGHT", bulkBar, "RIGHT", -16, 0)

    bulkBar:Hide()
    Main.bulkBar = bulkBar
    Main.bulkButtons = {
        keep = bKeep, mail = bulkMailBtn, auction = bAH,
        vendor = bVendor, clear = bClear,
    }

end

-- Part 6/6: the footer band and its buttons.
function Main.BuildFooter(px)
    -- 56px footer band with 1px top divider (QM-037 keeps the height: only the
    -- controls inside it change). QM-247: items content -- the footer's buttons
    -- act on the list, so it lives on the items page, and it is NAMED: the band
    -- is one of the three regions the player saw through SETTINGS at 65 %, so the
    -- suite pins it ("FacteurFooter") and a re-parent back to the window is a FAIL.
    local footer = CreateFrame("Frame", "FacteurFooter", Main.itemsPage)
    footer:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", px, px)
    footer:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -px, px)
    footer:SetHeight(FOOT_H)

    local footerBg = Solid(footer, "BACKGROUND", -5, C.footer)
    footerBg:SetAllPoints(footer)

    local footDiv = Solid(footer, "BORDER", 6, C.border)
    footDiv:SetPoint("TOPLEFT", footer, "TOPLEFT", 0, 0)
    footDiv:SetPoint("TOPRIGHT", footer, "TOPRIGHT", 0, 0)
    footDiv:SetHeight(px)

    -- QM-037: the primary action's numbers live in UI/Skin.lua (the theme moves
    -- them with the accent); this fallback keeps the file building without it,
    -- like C above.
    local ACT = (ns.Skin and ns.Skin.ACTION) or {
        fill = 0.75, hover = 0.90, press = 0.65,
        off = 0.11, offInk = 0.41, ghostInk = 0.70, size = 8, em = 0.06,
    }

    -- QM-071: ONE builder for the band. The player's decision after two rounds
    -- of "the Fill button still looks weird": "make the FILL button like the
    -- refresh button but with the border color accented." So the two controls
    -- are the SAME control -- dark panelAlt ground, the C.hover HIGHLIGHT wash,
    -- the band's own Main.FooterLabel at Skin.PX.body, no letterspacing, 26 px
    -- high -- and the ONLY thing that separates them is the border's colour:
    --   * REFRESH: C.borderControl, and it never moves;
    --   * FILL:    C.accent, whose alpha is the state (idle .75 / hover .90 /
    --              press .65, disabled = control border). `__border` carries the
    --              four edges AddBorder answered, so a state repaint has a table
    --              to tint; a button without it (the ghost) has nothing to move.
    -- QM-070's rule survives, and is now stricter: inside a band, neighbouring
    -- controls may not differ in text SIZE, FACE or FLAGS -- AND NOT IN SPACING
    -- EITHER. Both labels are built by Main.FooterLabel and stay at spacing 0.
    local function Make(labelText, width, handler, accentBorder)
        local b = CreateFrame("Button", nil, footer)
        b:SetSize(width, 26)

        local bBg = Solid(b, "BACKGROUND", -4, C.panelAlt)
        bBg:SetAllPoints(b)
        if accentBorder then
            rawset(b, "__border", AddBorder(b, C.accent, px))
            rawset(b, "__accentBorder", true)
        else
            AddBorder(b, C.borderControl, px)
        end

        local bHL = b:CreateTexture(nil, "HIGHLIGHT")
        bHL:SetTexture(WHITE8X8)
        ns.PaintTex(bHL, C.hover)
        bHL:SetAllPoints(b)

        -- QM-070: the ghost's label comes from the SAME builder as the CTA's,
        -- so the two can never wear different flags again.
        Main.FooterLabel(b, width - 12)
        -- QM-042's box rule still holds, and QM-071 made it the BAND's rule:
        -- both labels own the button's inner box (26 - 2 * the footer padding)
        -- and are justified MIDDLE. It has to be explicit -- an unsized string's
        -- height in this client follows its CURRENT font, so a fit that stepped
        -- down to 6 px could never read its way back up on the next paint.
        b.label:SetHeight(26 - 2 * px)
        ns.PaintText(b.label, C.text, ACT.ghostInk)
        b.label:SetText(labelText)
        -- QM-071: letterspacing is no longer a difference in the band -- the
        -- CTA's .06 em is gone with the filled surface. Stated explicitly, so a
        -- suite can see that BOTH of them are at 0.
        if type(b.label.SetSpacing) == "function" then b.label:SetSpacing(0) end

        b:SetScript("OnMouseDown", function(self)
            self.label:SetPoint("CENTER", self, "CENTER", 0, -1)
            self.__step = "press"
            PaintActionBorder(self, "press")
        end)
        b:SetScript("OnMouseUp", function(self)
            self.label:SetPoint("CENTER", self, "CENTER", 0, 0)
            self.__step = "hover"
            PaintActionBorder(self, "hover")
        end)
        b:SetScript("OnClick", handler)
        return b
    end

    -- QM-037: the footer is Fill (the CTA), Refresh (its ghost) and the mail
    -- summary on the right. Settings and Copy debug left this band -- the tab
    -- bar is the door to Settings (QM-032) and Copy debug is on that page.
    -- QM-071: the CTA is the ghost with an accent border -- same shape, same
    -- height, same label rule. `__primary` stays a flag (other code and the
    -- suite read it); it no longer implies a filled surface.
    mailButton = Make("FILL MAIL", 132, function() Main.FillMail() end, true)
    mailButton:SetPoint("LEFT", footer, "LEFT", 16, 0)
    rawset(mailButton, "__primary", true)

    -- QM-014 took the old Rescan button away because opening the window already
    -- scans and BAG_UPDATE keeps it current. QM-037 puts a ghost Refresh back for
    -- the cases nothing fires for (a vendor sale, a trade, a mail the client did
    -- not report): it is a redraw of the same path, not a second scanner.
    local refreshButton = Make("REFRESH", 92, function() Refresh(true) end)
    refreshButton:SetPoint("LEFT", mailButton, "RIGHT", 8, 0)
    rawset(refreshButton, "__qmGhost", true)

    mailButton:SetScript("OnEnter", function(self)
        self.__step = "hover"
        PaintActionBorder(self, "hover")
        if not GameTooltip then return end
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        local to = self.__to
        if to then
            GameTooltip:AddLine("Fill the Send Mail page for " .. to, C.text[1], C.text[2], C.text[3])
            GameTooltip:AddLine((("%d item(s) for %s; one mail holds %d stack(s), the rest wait for the next press.")
                :format(self.__count or 0, to, tonumber(Mail.ATTACHMENTS) or 12)),
                ns.Shade(C.textDim))
        else
            GameTooltip:AddLine("Nothing to mail right now", C.text[1], C.text[2], C.text[3])
        end
        if not MailboxOpen() then
            GameTooltip:AddLine("No mailbox open (Fill mail needs one)", ns.Shade(C.textDim))
        end
        GameTooltip:Show()
    end)
    mailButton:SetScript("OnLeave", function(self)
        self.__step = nil
        PaintActionBorder(self, "fill")
        if GameTooltip then GameTooltip:Hide() end
    end)

    -- The mail summary, right aligned. Pinned between the ghost's right edge and
    -- the footer's right edge, so no count on the CTA can ever push into it.
    local note = Main.Px(ns.FontString(footer, "FacteurFooterNote", "OVERLAY", "GameFontNormalSmall"), "meta")
    note:SetPoint("LEFT", refreshButton, "RIGHT", 12, 0)
    note:SetPoint("RIGHT", footer, "RIGHT", -16, 0)
    note:SetJustifyH("RIGHT")
    note:SetWordWrap(false)
    ns.PaintText(note, C.textMuted)
    note:SetText("")
    rawset(mailButton, "note", note)

end

-- /fac test : run the addon against the live game and report PASS/FAIL to
-- chat, plus one diagnostics line per suspect API. Everything is guarded so
-- one bad call can't stop the rest.
local function RunTest()
    local pass, fail, lines = 0, 0, {}
    local function check(name, cond)
        lines[#lines + 1] = "|c" .. (cond and "ff28f43" or "ffff3434")
            .. (cond and "PASS" or "FAIL") .. "|r  " .. name
        if cond then pass = pass + 1 else fail = fail + 1 end
    end
    local function note(text) lines[#lines + 1] = "|cff888888  " .. text .. "|r" end

    -- 1. Namespace wiring.
    check("core loaded", type(ns) == "table" and type(ns.Call) == "function")
    check("modules wired", type(ns.Alts) == "table" and type(ns.Judge) == "table"
        and type(ns.Scan) == "table" and type(ns.Mail) == "table")

    -- 2. The bag scan against the real client, guarded.
    local okScan, slots = pcall(function() return ns.Scan:All() end)
    check("bag scan runs", okScan and type(slots) == "table")
    check(("scan saw %d filled slots"):format((okScan and type(slots) == "table") and #slots or 0),
        okScan and type(slots) == "table")

    -- 3. Judge every slot, guarded; count verdicts.
    if okScan and type(slots) == "table" then
        local okV, rows = pcall(function()
            local out = {}
            for _, e in ipairs(slots) do
                local v, reason, to = ns.Judge:Verdict(e)
                out[#out + 1] = { v = v, reason = reason, to = to, e = e }
            end
            return out
        end)
        check("judge runs over every slot", okV and type(rows) == "table")
        if okV and type(rows) == "table" then
            local keep, mail, look = 0, 0, 0
            for _, r in ipairs(rows) do
                if r.v == "keep" then keep = keep + 1
                elseif r.v == "mail" then mail = mail + 1
                else look = look + 1 end
            end
            check(("verdicts: %d keep, %d mail, %d look"):format(keep, mail, look), true)
            local shown = 0
            for _, r in ipairs(rows) do
                if r.v == "mail" and shown < 3 then
                    shown = shown + 1
                    note(("route: %s -> %s"):format(Name_of(r.e), tostring(r.to)))
                end
            end
        end
    end

    -- 4. Both windows build and show without a Lua error.
    local okBuild, err = pcall(function() Main:Build() end)
    check("main window builds", okBuild)
    if not okBuild then note("build error: " .. tostring(err)) end
    if okBuild then
        local okShow, serr = pcall(function() frame:Show() Refresh() end)
        check("main window shows + lists", okShow)
        if not okShow then note("show error: " .. tostring(serr)) end
        frame:Hide()
    end
    local okSet, setErr = pcall(function() ns.Settings:Open() end)
    check("settings window builds", okSet)
    if not okSet then note("settings error: " .. tostring(setErr)) end

    -- 5. Autocomplete pool: how many toon names the addon can offer.
    local pool = {}
    local okPool, p = pcall(function() return ns.Settings:Candidates() end)
    if okPool and type(p) == "table" then pool = p end
    check(("autocomplete offers %d name(s)"):format(#pool), #pool > 0)
    if #pool > 0 then
        local names = {}
        for i = 1, math.min(#pool, 6) do names[#names + 1] = pool[i] end
        note("names: " .. table.concat(names, ", "))
    end

    -- 6. Mail driver: never touches the mailbox unless the Send Mail page is open.
    local okMail = pcall(function()
        if _G.SendMailFrame and _G.SendMailFrame:IsShown() then
            ns.Mail:Fill({ to = "Test", items = {} })
        end
    end)
    check("mail driver safe when no mailbox", okMail)

    -- 7. Diagnostics: the real shape of what the client hands back.
    local d = ns.Call({ "C_Container.GetContainerItemInfo" }, 0, 1)
    if type(d) == "table" then
        local keys = {}
        for k, v in pairs(d) do
            local tv = type(v)
            if tv ~= "table" and tv ~= "function" and tv ~= "userdata" then
                keys[#keys + 1] = k .. "=" .. tostring(v)
            end
        end
        table.sort(keys)
        note("slot 0/1 fields: " .. table.concat(keys, " "))
    else
        note("slot 0/1 returned nothing (empty backpack slot 1?)")
    end
    if okScan and type(slots) == "table" then
        for _, e in ipairs(slots) do
            if e.classID == 4 or e.classID == 2 then
                note(("gear probe: %s class=%s sub=%s equipLoc=%s ilvl=%s bound=%s")
                    :format(Name_of(e), tostring(e.classID), tostring(e.subclassID),
                        tostring(e.equipLoc), tostring(e.iLvl), tostring(e.bound)))
                break
            end
        end
        if #slots > 0 and not slots[1].icon then
            note("no icon resolved for " .. Name_of(slots[1]))
        end
    end
    -- QM-077: what the client answered about the HOVERED item, and which
    -- argument shape it answered through. Hover the item, run /fac test, paste
    -- the use: line -- it carries minLevel and the player's own UnitLevel, so
    -- "requires level" and "can't use" stop being the same sentence.
    if ns.Debug and type(ns.Debug.HoveredUseLine) == "function" then
        local okUse, useLine = pcall(ns.Debug.HoveredUseLine)
        note(okUse and tostring(useLine) or "use: nothing hovered - hover the item, then /fac test")
    end
    note("interface " .. tostring((select(4, GetBuildInfo()))))

    for _, l in ipairs(lines) do ns.Print(l) end
    ns.Print(("|c%s%d passed|r  |c%s%d failed|r")
        :format(pass > 0 and "ff28f43" or "ff888888", pass,
            fail > 0 and "ffff3434" or "ff888888", fail))
end

-- Slash commands.
SLASH_FACTEUR1, SLASH_FACTEUR2 = "/fac", "/facteur"
SlashCmdList.FACTEUR = function(msg)
    local raw = msg or ""        -- keeps the case of a typed name (/fac who Bob)
    msg = raw:lower()
    if msg:match("^mail") then
        Main.FillMail()
        return
    end
    if msg:match("^test") then
        local ok, err = pcall(RunTest)
        if not ok then ns.Print("test crashed: " .. tostring(err)) end
        return
    end
    -- /fac rescan -- a forced pass over the bags (QM-014: the footer button is
    -- gone; the window already scans when it opens, this is for a window that is
    -- already up).
    if msg:match("^rescan") then
        if not frame then Main:Build() end
        if frame and not frame:IsShown() then
            -- Showing runs the automatic pass (no report); the manual one below
            -- is the one that speaks, so /fac rescan reads exactly like the
            -- button (QM-052: one function, one line).
            frame:Show()
        end
        Refresh(true)
        ns.Print(("rescanned: %d stack(s) in the bags"):format(data and data.total or 0))
        return
    end
    -- /fac gold       -- retired with the GOLD tab (QM-176): Midas owns net
    -- /fac gold send  -- worth and the ledger; only the mail-money fill stays,
    --                    because that is the Send Mail rule, not a gold view.
    if msg:match("^gold") then
        if msg:match("send") then
            local ok, why = ns.Gold:MailExcess()
            if not ok then ns.Print(why or "couldn't fill the mail") end
            return
        end
        ns.Print("gold: retired - see Midas (net worth + /midas trades)")
        return
    end
    -- /fac digest -- QM-239: the session digest on demand. The LOGIN one is
    -- gated by FacteurDB.flags.digest (absent = on); this path always prints and
    -- refreshes the account-wide stamp. It reads the last judged pass and the
    -- inbox ledger, and never touches the client.
    if msg:match("^digest") then
        local digest = ns.Digest
        if type(digest) ~= "table" or type(digest.Run) ~= "function" then
            ns.Print("digest: module not loaded (Logic/Digest.lua)")
            return
        end
        digest.Run()
        return
    end
    -- /fac feature orders on|off -- the console escape hatch for the ORDERS
    -- tab's flag (QM-080). The SWITCH on the settings page is the door; this is
    -- the one line a report can carry when the switch itself is the question.
    local feature, value = msg:match("^feature%s+(%S+)%s*(.-)%s*$")
    if feature then
        local orders = ns.Orders
        -- QM-190: the BANK side panel's escape hatch. The Settings BUTTON is the
        -- door; this line exists so a report can carry the state.
        if feature == "bank" then
            local judge = ns.Judge
            if type(judge) ~= "table" or type(judge.SetBankFlag) ~= "function" then
                ns.Print("bank: the judge module is not loaded (Logic/Judge.lua)")
                return
            end
            local on = (value == "on" or value == "1" or value == "true")
            judge.SetBankFlag(on)
            if not on then
                local panel = ns.BankPanel
                if type(panel) == "table" and type(panel.Close) == "function" then
                    pcall(panel.Close, panel)
                end
            end
            ns.Print(("bank: %s (the BANK chip is built at load - /reload to apply)"):format(
                on and "on" or "off"))
            return
        end
        if feature ~= "orders" or type(orders) ~= "table" then
            ns.Print("feature: unknown feature (only: orders, bank)")
            return
        end
        local on = (value == "on" or value == "1" or value == "true")
        orders.SetFlag(on)
        ns.Print(("orders: %s (the tab is built at load - /reload to apply)"):format(on and "on" or "off"))
        return
    end
    -- /fac orders -- the shopping list as chat lines (the TAB is the UI; this is
    -- what a paste-back carries). Read-only: nothing is bought, nothing mailed.
    if msg:match("^orders") then
        local orders = ns.Orders
        if type(orders) ~= "table" then ns.Print("orders: module missing") return end
        if not orders.On() then
            ns.Print("orders: off - turn it on with the Orders switch on the settings page")
            return
        end
        -- /fac orders list -- QM-081: the Auctionator batch string, exactly what
        -- the header button copies (list name^item^item, the format
        -- Source/Shopping/ImportExport.lua imports).
        if msg:match("^orders%s+list") then
            local shop = ns.ShopList
            local text = ""
            if type(shop) == "table" and type(shop.String) == "function" then
                local ok, got = pcall(shop.String)
                text = ok and type(got) == "string" and got or ""
            end
            if text == "" then
                ns.Print("orders: nothing to list - no open orders")
            else
                ns.Print(text)
            end
            return
        end
        local rows = orders.Deficits()
        local total = orders.Total(rows)
        ns.Print(total.text)
        for _, r in ipairs(rows) do
            ns.Print((("  %-20s %-10s %4d asked, have %s, buy %d (%s)%s"):format(
                r.name, tostring(r.toon), r.requested, r.haveText, r.buy, r.state,
                r.fit == "none" and " - no price" or (r.fit == "over" and (" - " .. r.priceText) or ""))))
        end
        return
    end
    -- /fac plan -- QM-242: the POSTING PLAN as chat lines. Read-only: it ranks
    -- the surplus by gold per bag slot, says the rule that decided each row and
    -- sums the post rows; the click that posts is still the AH panel's.
    if msg:match("^plan") then
        local posting = ns.Posting
        if type(posting) ~= "table" or type(posting.PlanNow) ~= "function" then
            ns.Print("posting module not loaded (Logic/Posting.lua)")
        else
            posting.PlanNow()
        end
        return
    end
    if msg:match("^s") then
        if ns.Settings and ns.Settings.Open then ns.Settings:Open() end
        return
    end
    -- /fac who <Name>  -- teach the settings autocomplete a toon it has not seen.
    -- Matched against the RAW text: the whole message is lower-cased for the
    -- command words, and storing "bob" for "Bob" leaked into the autocomplete and
    -- the mail-target list (0.19.5).
    local who = raw:match("^[Ww][Hh][Oo]%s+(.+)$")
    if who then
        who = who:match("^%s*(.-)%s*$"):gsub("%s+", " ")
        if who ~= "" then
            if type(ns.db.known) ~= "table" then ns.db.known = {} end
            ns.db.known[who] = true
            ns.Print(("remembered %s (%d toon(s) known)"):format(who, (function()
                local n = 0
                for _ in pairs(ns.db.known) do n = n + 1 end
                return n
            end)()))
        end
        return
    end
    if msg:match("^who") then
        local names = {}
        for name in pairs(type(ns.db.known) == "table" and ns.db.known or {}) do
            names[#names + 1] = name
        end
        table.sort(names)
        ns.Print(#names .. " toon(s): " .. table.concat(names, ", "))
        return
    end
    -- /fac why <item>  -- QM-240: one sentence naming the gate that decided the
    -- item, in the gates' own words. READ-ONLY: it reads the last judged pass
    -- and the order store, and writes nothing. Matched on the RAW text: a typed
    -- item NAME keeps its case (the trap /fac who hit in 0.19.5).
    if msg:match("^why%s*$") then
        ns.Print(type(ns.Why) == "table" and ns.Why.USAGE or "why: the module is not loaded (Logic/Why.lua)")
        return
    end
    local whyArg = raw:match("^[Ww][Hh][Yy]%s+(.+)$")
    if whyArg then
        local why = ns.Why
        if type(why) ~= "table" or type(why.Explain) ~= "function" then
            ns.Print("why: the module is not loaded (Logic/Why.lua)")
            return
        end
        local ok, line, noAnswer = pcall(why.Explain, whyArg)
        if not ok then
            ns.Print("why: could not answer (" .. tostring(line) .. ")")
        else
            ns.Print(line or tostring(noAnswer or "no answer"))
        end
        return
    end
    -- /fac debug          -- the full state dump (chat + copy window)
    -- /fac debug mail     -- the dump plus the last Fill() attempt
    -- /fac debug settings -- what the settings window and autocomplete really got
    -- /fac debug open     -- same, forcing the autocomplete open
    if msg:match("^debug") then
        if ns.Debug and ns.Debug.Slash then
            ns.Debug.Slash(msg:match("^debug%s*(.-)%s*$"))
        else
            ns.Print("debug module missing")
        end
        return
    end
    -- /fac clear -- drop every manual classification
    if msg:match("^clear") then
        -- Both manual layers: the per-item verdicts AND the "Keep N here" caps.
        -- Clearing only the first let the caps keep mailing the surplus away after
        -- the player believed everything was reset (0.19.5).
        ns.db.overrides = {}
        ns.db.keepCounts = {}
        ns.Print("manual classifications cleared (verdicts and keep counts)")
        Refresh()
        return
    end
    Main:Toggle()
end

ns.Main = Main

-- Alts you have mailed turn up as inbox senders, which is the client's own
-- data (GetInboxHeaderInfo) -- so the settings autocomplete learns your toons
-- without borrowing another addon's saved variables.
local HARVEST_BLOCK = {
    ["Auction House"] = true, ["Blizzard"] = true, ["Postmaster"] = true,
}

local function HarvestSenders()
    if type(ns.db.known) ~= "table" then ns.db.known = {} end
    local count = tonumber(ns.Call("GetInboxNumItems")) or 0
    local added = 0
    for i = 1, math.min(count, 40) do
        local _, _, sender = ns.Call("GetInboxHeaderInfo", i)
        if type(sender) == "string" then
            sender = sender:gsub("%s+", " ")
            if sender:match("^%u%l+ %u%l+$") and not HARVEST_BLOCK[sender]
                and ns.db.known[sender] == nil then
                ns.db.known[sender] = (type(time) == "function") and time() or true
                added = added + 1
            end
        end
    end
    if added > 0 then
        ns.Print(("%d toon name(s) learned from your mail."):format(added))
    end
end
Main.HarvestSenders = HarvestSenders

--- QM-088: the mailbox session is over -- take the BOUND window down. `askLive`
--- is for the movement backstop, the one caller that must re-ask the client
--- whether a mailbox is still up (a client can drop the frame on range without
--- firing MAIL_CLOSED); a MAIL_CLOSED caller already knows. A window opened
--- away from any mailbox was never bound, so this never touches it -- QM-010's
--- useful half stays where it was.
local function EndMailboxSession(askLive)
    if not mailboxBound then return false end
    if askLive and MailboxOpen() then return false end
    mailboxBound = false
    mailAutoOpened = false
    if frame and frame:IsShown() then frame:Hide() end
    return true
end

-- Boot: keep the current toon's name fresh (and remember it, so the settings
-- autocomplete learns every character you log in on) and reflect bag changes.
local boot = CreateFrame("Frame")
boot:RegisterEvent("PLAYER_LOGIN")
boot:RegisterEvent("UNIT_INVENTORY_CHANGED")
boot:RegisterEvent("BAG_UPDATE")
boot:RegisterEvent("MAIL_SHOW")
-- The Fill mail button and the empty state both read "is a mailbox open".
pcall(boot.RegisterEvent, boot, "MAIL_CLOSED")
-- QM-088: the range-exit backstop. Confirmed on 16001 (wow_api_event_search,
-- flavor forever: PLAYER_STARTED_MOVING, system Unit, no payload), and cheap.
pcall(boot.RegisterEvent, boot, "PLAYER_STARTED_MOVING")
pcall(boot.RegisterEvent, boot, "PLAYER_REGEN_DISABLED")
pcall(boot.RegisterEvent, boot, "PLAYER_REGEN_ENABLED")
boot:RegisterEvent("PLAYER_MONEY")
boot:SetScript("OnEvent", function(_, event)
    if event == "PLAYER_LOGIN" then
        local name = (ns.PlayerName and ns.PlayerName())
            or ns.Call({ "UnitName" }, "player") or ""
        if name ~= "" then
            if type(ns.db.known) ~= "table" then ns.db.known = {} end
            ns.db.known[name] = (type(time) == "function") and time() or true
        end
        return
    end
    if event == "PLAYER_REGEN_DISABLED" then
        CancelDrag()
        if HideMenu then HideMenu() end
        SyncCombatState()
        return
    end
    if event == "PLAYER_REGEN_ENABLED" then
        if frame and not InCombat() then
            pcall(frame.EnableKeyboard, frame, true)
            if frame.SetPropagateKeyboardInput then
                pcall(frame.SetPropagateKeyboardInput, frame, true)
            end
        end
        SyncCombatState()
        -- QM-191: a MINIMIZE asked for in combat finishes here (Main.Minimize
        -- refuses while the lockdown is up and prints that it queued).
        if Main.minimizePending then Main.Minimize() end
        return
    end
    if event == "MAIL_SHOW" then
        pcall(HarvestSenders)
        -- QM-010/QM-088: the window follows the mailbox. Combat still never
        -- steals the screen (QM-010, unchanged), but ANY window that is up with
        -- a mailbox is BOUND to that session now -- the player's own included --
        -- so MAIL_CLOSED takes it down whoever opened it (QM-088).
        if not InCombat() then
            if not frame then Main:Build() end
            if frame and not frame:IsShown() then
                mailAutoOpened = true
                frame:Show()                 -- OnShow binds it: the mailbox is up
            end
        end
        if frame and frame:IsShown() then
            mailboxBound = MailboxOpen()
            QueueRefresh()
        end
        return
    end
    if event == "MAIL_CLOSED" then
        EndMailboxSession(false)
        return
    end
    if event == "PLAYER_STARTED_MOVING" then
        -- QM-088 belt and braces: a client that drops the mailbox on range
        -- without firing MAIL_CLOSED. Only asks while the window is bound, and
        -- a player moving with the mailbox still up keeps the window.
        EndMailboxSession(true)
        return
    end
    if event == "PLAYER_MONEY" then
        -- QM-046: QM records nothing; the settings Gold column only refills its
        -- two keep boxes.
        if ns.Settings and ns.Settings.RefreshGold then ns.Settings:RefreshGold() end
        return
    end
    if frame and frame:IsShown() then QueueRefresh() end
end)
