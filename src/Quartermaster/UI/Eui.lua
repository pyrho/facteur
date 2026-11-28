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

-- pcall a skin routine; a stray call must never break the host addon.
local function Safe(fn, ...)
    if not fn then return end
    pcall(fn, ...)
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
    if fn then Safe(fn, frame) end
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
end

local function Register()
    if not HasEUI() then return end
    EllesmereUI.RegisterSkin("Quartermaster", function(S)
        residentS = residentS or S
        Replay()
    end)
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
