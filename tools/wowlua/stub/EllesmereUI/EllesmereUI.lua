-- EllesmereUI.lua -- QM-235 test-corpus stub of the EllesmereUI skin facade.
--
-- NEVER SHIPPED. tools/wowlua/stage.sh copies this folder into the throwaway
-- wowlua package as `test.addons` so Facteur's UI/Skin.lua reads the face the
-- PLAYER runs (EllesmereUI's global font, Expressway), not the emulator's
-- FRIZQT default. Every width the emulated render measures is then the width
-- his client draws.
--
-- The surface is the one the shipped readers ask for, nothing more:
--   * the GLOBAL side (Skin.lua's ResolveFontPath fallback):
--       EllesmereUI.GetFontPath(key) -> the path
--       EllesmereUI.EXPRESSWAY       -> the path
--   * the FACADE side (the table RegisterSkin hands UI/Eui.lua's callback):
--       S.GetFont()                  -> path, flag   (Skin.ResolveFontPath reads it FIRST)
--       S.GetAccentColor / S.GetPanelColor -> nil, so Skin keeps its own fallback
--       S.OnLooksChanged(fn)         -> kept, fired never (this stub has no theme changes)
--       S.Shell / S.Panel / ...      -> no-ops (a frame EUI would skin keeps our look)
--
-- The real addon (EllesmereUI_SharedHelpers.lua:67, EllesmereUIBlizzardSkin_SkinAPI.lua)
-- queues RegisterSkin and dispatches at PLAYER_LOGIN; this stub answers at load,
-- which is earlier and therefore deterministic in the emulator.
--
-- The path is the client's own, character for character:
-- EllesmereUI.lua:294 MEDIA_PATH = "Interface\\AddOns\\EllesmereUI\\media\\"
-- EllesmereUI.lua:377 EXPRESSWAY = MEDIA_PATH .. "fonts\\Expressway.ttf"
local addonName, ns = ...

local EUI = {}
EUI._isQm235Stub = true
EUI.MEDIA_PATH = "Interface\\AddOns\\EllesmereUI\\media\\"
EUI.EXPRESSWAY = EUI.MEDIA_PATH .. "fonts\\Expressway.ttf"
EUI.FONT_FLAG = ""          -- his global font wears no outline (EUI's own default)

local looksHooks = {}

--- The resolved path for a module key; the stub's answer is the same face for
--- every key (the player runs one global font, no per-module override).
function EUI.GetFontPath(_addonKey)
    return EUI.EXPRESSWAY
end

--- EUI's name for the same question (EllesmereUI_Fonts.lua's reader).
function EUI.GetFontName(_addonKey)
    return "Expressway"
end

--- The outline flag the real facade publishes per module ("", "OUTLINE", ...).
function EUI.GetFontOutlineFlag(_addonKey)
    return EUI.FONT_FLAG
end

--- The facade S: a fresh table per registration, as the real dispatcher builds one.
local function MakeFacade()
    local S = { apiVersion = 4 }
    function S.GetFont()
        return EUI.EXPRESSWAY, EUI.FONT_FLAG
    end
    function S.GetFontPath(_addonKey)
        return EUI.EXPRESSWAY
    end
    -- nil answers: Skin.Accent/Skin.Panel fall back to Facteur's own tokens, so
    -- the stub changes the FACE and nothing else.
    function S.GetAccentColor() end
    function S.GetPanelColor() end
    function S.IsEnabled() return true end
    function S.OnLooksChanged(fn)
        if type(fn) == "function" then looksHooks[#looksHooks + 1] = fn end
    end
    -- The primitives Facteur calls through ns.Eui (Eui.lua Safe() ignores a nil
    -- answer but a missing field would be "no skin", not "a skin that draws nothing").
    local function noop() end
    for _, name in ipairs({ "Shell", "Panel", "Inset", "Button", "WhiteButtonLabel",
        "StateButtonLabel", "EditBox", "Checkbox", "Dropdown", "ScrollBar", "Tab",
        "CloseButton", "PageButton", "SquareIcon", "ItemButton", "SortHeaderBar",
        "White", "ApplyBarFill", "FadeRegions", "FadeNineSlice" }) do
        S[name] = noop
    end
    return S
end

--- EllesmereUI.RegisterSkin(name, fn): the stub dispatches the skin callback at
--- load (the real one queues until PLAYER_LOGIN). A duplicate name is ignored,
--- exactly as the real registry does.
EUI._skinRegistry = {}
function EUI.RegisterSkin(name, applyFn)
    if type(name) ~= "string" or name == "" or type(applyFn) ~= "function" then return end
    for _, entry in ipairs(EUI._skinRegistry) do
        if entry.name == name then return end
    end
    EUI._skinRegistry[#EUI._skinRegistry + 1] = { name = name, apply = applyFn }
    local ok = pcall(applyFn, MakeFacade())
    if not ok then
        -- A stub may not break the addon under test: surface it in the log.
        print("|cffff5555QM-235 stub: skin callback for " .. name .. " failed|r")
    end
    return true
end

_G.EllesmereUI = EUI
