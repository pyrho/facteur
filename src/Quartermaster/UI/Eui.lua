-- UI/Eui.lua
-- Matches EllesmereUI's look when that UI is present, via its public skin
-- API. Without EUI the frames keep a plain default look — the addon works
-- either way. Every primitive is pcall'd so a skinning call can never break
-- the addon.

local _, ns = ...

local Eui = {}

local function HasEUI()
    return EllesmereUI ~= nil and type(EllesmereUI.RegisterSkin) == "function"
end

-- pcall a skin routine; a stray call must never break the host addon. Returns
-- whether the routine actually ran (QM-030 needs the answer before it hides a
-- glyph as "the skin replaced it").
local function Safe(fn, ...)
    if not fn then return false end
    local ok = pcall(fn, ...)
    return ok
end

-- Paint a frame with EUI's Shell or Panel. Re-run each time the window
-- shows, in case EUI re-registered with a new theme.
local function Sketch(S, frame, kind, residentHolders)
    if not frame then return end
    local fn = (kind == "panel") and S.Panel or S.Shell
    Safe(fn, frame)
    if residentHolders then residentHolders[frame] = true end
end

local residentS
local residentHolders = {}
local pendingWidgets = {}   -- { kind = "Button"/"EditBox"/"CloseButton", frame }

local function SkinWidget(S, kind, frame)
    local fn = S[kind]
    if not fn then return false end
    local ok = Safe(fn, frame)
    -- QM-030: the house close skin draws its OWN X texture (EllesmereUIBlizzardSkin
    -- WindowEngine WSkin.CloseButton -> atlas "uitools-icon-close"), so the
    -- fontstring on the button would be a second glyph -- the doubled X the
    -- player reported. One control, one glyph: whichever side draws, the other
    -- steps aside. Our X shows when no skin ever lands (no EUI, or skinning
    -- turned off for this addon, in which case the callback never runs).
    if kind == "CloseButton" and ok and type(frame) == "table" then
        local glyph = rawget(frame, "__qmGlyph")
        if type(glyph) == "table" and glyph.Hide then
            pcall(glyph.Hide, glyph)
            -- ...and say so: the skin owns the glyph on this button now (the
            -- suite reads this tag; a hidden fontstring alone is unobservable
            -- because the stub hides every child of a hidden window).
            rawset(frame, "__qmSkinGlyph", true)
        end
    end
    return true
end

-- QM-033: the face QM draws with is UI/Skin.lua's business; a skin
-- (re)registration is exactly when EUI's font may have moved, so ask the skin
-- to re-apply it to every string QM owns. Guarded: no Skin, no EUI, no-op.
local function RefreshFonts()
    local skin = ns.Skin
    if type(skin) ~= "table" or type(skin.RefreshFonts) ~= "function" then return end
    pcall(skin.RefreshFonts)
end

local function Replay()
    if not residentS then return end
    for _, entry in ipairs(pendingWidgets) do
        SkinWidget(residentS, entry.kind, entry.frame)
    end
    for frame in pairs(residentHolders) do
        if frame and (frame.IsShown and frame:IsShown()) then
            Sketch(residentS, frame, "shell", nil)
        end
    end
    -- After the skin, never before: EUI repaints its own children and a font
    -- applied first would be the stale one.
    RefreshFonts()
end

-- QM-035: ask the skin layer to re-read EllesmereUI's accent / panel / font
-- and repaint everything QM drew from them. Guarded: no Skin, no-op.
local function RefreshTheme()
    local skin = ns.Skin
    if type(skin) ~= "table" or type(skin.RefreshTheme) ~= "function" then return end
    pcall(skin.RefreshTheme, skin)
end

-- The skin callback. EllesmereUI runs it once, hands it the facade S, and from
-- then on tells us about a theme change through S.OnLooksChanged.
--   * ns.Eui.S holds the facade: UI/Skin.lua's readers (Accent, Panel, FontPath)
--     read through it, each behind a pcall + a type check;
--   * the looks callback is registered inside a pcall (an older EUI without
--     OnLooksChanged degrades to "re-read on the next skin replay");
--   * then ONE refresh, so a window that was already built takes the live look.
local function OnSkin(S)
    residentS = residentS or S
    Eui.S = S
    if type(S) == "table" and type(S.OnLooksChanged) == "function" then
        pcall(S.OnLooksChanged, function() RefreshTheme() end)
    end
    Replay()
    RefreshTheme()
end
Eui.OnSkin = OnSkin

local function Register()
    if not HasEUI() then return end
    pcall(EllesmereUI.RegisterSkin, "Quartermaster", OnSkin)
end
Eui.Register = Register

-- Skin now when the facade is in, else remember the widget and paint it the
-- moment EUI's callback lands (controls built at load time used to stay plain).
local function Widget(kind, frame)
    if residentS then
        SkinWidget(residentS, kind, frame)
    else
        pendingWidgets[#pendingWidgets + 1] = { kind = kind, frame = frame }
    end
    return frame
end

-- Paint a window (main or settings) when it is shown. Call from OnShow.
function Eui.PaintShell(frame)
    if not residentS then Register() end
    if residentS then
        Sketch(residentS, frame, "shell", residentHolders)
        RefreshFonts()
    end
end

-- A button skinned to EUI's look, or a plain one without EUI.
function Eui.Button(frame)
    return Widget("Button", frame)
end

function Eui.EditBox(frame)
    return Widget("EditBox", frame)
end

function Eui.CloseButton(frame)
    return Widget("CloseButton", frame)
end

ns.Eui = Eui

-- Queue the registration at load: EUI may load after us (OptionalDeps in the
-- toc usually prevents it) and its API queues either way.
Register()
