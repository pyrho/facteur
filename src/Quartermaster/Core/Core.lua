-- Core/Core.lua
-- A shared namespace and small helpers. Everything game-facing is wrapped
-- so one bad call never stops the addon.

local _, ns = ...

ns.version = "0.1.0"

-- The account-wide save. TOC declares QuartermasterDB.
ns.db = _G.QuartermasterDB or {}
if not _G.QuartermasterDB then _G.QuartermasterDB = ns.db end

-- If the client restores saved variables AFTER this file runs (it does on some
-- builds), the table above is an orphan: writes land in it, the real database
-- replaces the global later, and nothing is ever loaded from disk or saved.
-- That silently empties roles/known/overrides every session. ADDON_LOADED is
-- the guaranteed point, so re-point ns.db there and migrate what we wrote.
function ns.BindDB()
    local saved = _G.QuartermasterDB
    if type(saved) ~= "table" then return false end
    if saved == ns.db then return true end
    local orphan = ns.db
    ns.db = saved
    if type(orphan) == "table" then
        for k, v in pairs(orphan) do
            if saved[k] == nil then saved[k] = v end
        end
    end
    return true
end

local binder = CreateFrame("Frame")
binder:RegisterEvent("ADDON_LOADED")
binder:SetScript("OnEvent", function(_, _, addon)
    if addon == "Quartermaster" then ns.BindDB() end
end)

_G.Quartermaster = ns

-- Call a (possibly guarded) WoW global. Accepts a function, a global name as
-- a string (dotted paths like "C_Container.GetContainerItemInfo" resolve
-- through tables), or a list of such names to fall back across (modern then
-- legacy). Returns nil on any error so a missing API quietly gives nil
-- instead of an error frame. Carries enough returns for GetItemInfo (15).
local function Resolve(name)
    if type(rawget(_G, name)) == "function" then return rawget(_G, name) end
    local obj = _G
    for part in (name .. ""):gmatch("[^.]+") do
        obj = obj and obj[part]
    end
    return type(obj) == "function" and obj or nil
end

local function Call(path, ...)
    local fn = path
    if type(path) == "table" then
        for _, name in ipairs(path) do
            fn = Resolve(name)
            if fn then break end
        end
    elseif type(path) == "string" then
        fn = Resolve(path)
    end
    if type(fn) ~= "function" then return nil end
    local results = { pcall(fn, ...) }
    if not results[1] then return nil end
    table.remove(results, 1)
    return unpack(results)
end
ns.Call = Call

-- Chat line with the QM: prefix so the message throttle never collides.
function ns.Print(text)
    Call({ "C_ChatInfo.Print", "print" },
        ("|cff4f8bbdQuartermaster|r %s"):format(type(text) == "string" and text or tostring(text)))
end

-- Plain color helper: "color" is "rrggbbaa".
function ns.Color(color)
    return "|cff" .. color
end

-- Two toon names can be written "First" or "First Last": Forever characters
-- carry a surname and mail targets are addressed with it, but UnitName's
-- first return is only the given name. Butler's MailFill hunts the surname
-- across these same calls, so do the same, cheapest first.
function ns.PlayerName()
    local first = ns.Call({ "UnitName" }, "player") or ""
    if first == "" then return "" end
    for _, path in ipairs({ "UnitName", "UnitFullName" }) do
        local a, b = ns.Call(path, "player")
        if type(a) == "string" and a ~= "" and a:lower() == first:lower()
            and type(b) == "string" and b ~= "" and b ~= a and not b:find("[%-]") then
            return first .. " " .. b
        end
    end
    local full = ns.Call({ "GetUnitName" }, "player", true)
    if type(full) == "string" and full ~= "" then
        local noRealm = full:match("^(.-)%-") or full
        if noRealm:lower():sub(1, #first) == first:lower() and noRealm:find(" ", 1, true) then
            return noRealm
        end
    end
    return first
end

--- Register a named frame in the client's own UISpecialFrames list so ESC
--- closes it. Entries are global frame names; later entries win, so a popup
--- registered after its window closes first.
function ns.EscClose(name)
    if type(UISpecialFrames) ~= "table" or type(name) ~= "string" then return end
    for _, existing in ipairs(UISpecialFrames) do
        if existing == name then return end
    end
    UISpecialFrames[#UISpecialFrames + 1] = name
end

--- The professions THIS character actually has, from the client itself:
--- GetProfessionInfo's skillLine id (locale-proof) -> the role key used by
--- /qms. This is what lets the role list fill itself as you log each alt;
--- no addon's data needed.
local SKILLLINE_ROLE = {
    [171] = "alchemy",
    [164] = "blacksmithing",
    [333] = "enchanting",
    [165] = "leatherworking",
    [197] = "tailoring",
    [185] = "cooking",
}

function ns.MyProfessions()
    local out = {}
    local ok = pcall(function()
        if type(GetProfessions) ~= "function" then return end
        local profs = { GetProfessions() }
        for _, index in ipairs(profs) do
            if index then
                local name, icon, rank, maxRank, spellOffset, skillLine =
                    GetProfessionInfo(index)
                local role = skillLine and SKILLLINE_ROLE[skillLine]
                if role then
                    out[role] = { name = name, rank = rank, maxRank = maxRank }
                end
            end
        end
    end)
    if not ok then return {} end
    return out
end

--- Fill any role this character is empty for with this character's name.
--- Returns the list of role keys that were filled.
function ns.FillRolesFromProfessions()
    local filled = {}
    if not (ns.Alts and ns.PlayerName) then return filled end
    local me = ns.PlayerName()
    if me == "" then return filled end
    local profs = ns.MyProfessions()
    for role in pairs(profs) do
        local current = ns.Alts:Toon(role)
        if not current or current == "" then
            ns.Alts:Set(role, me)
            filled[#filled + 1] = role
        end
    end
    table.sort(filled)
    return filled
end

-- At login, take the professions this character actually has and fill the
-- empty roles. You never have to tell Quartermaster the obvious.
local filler = CreateFrame("Frame")
filler:RegisterEvent("PLAYER_LOGIN")
filler:SetScript("OnEvent", function()
    local ok, filled = pcall(ns.FillRolesFromProfessions)
    if ok and type(filled) == "table" and #filled > 0 then
        ns.Print(("recorded this toon's professions: %s"):format(table.concat(filled, ", ")))
    end
end)

-- Two toon names can be written "First" or "First Last"; compare the first
-- word as well as the whole string. Without this, "never mail to yourself"
-- fails the moment a full name is configured.
function ns.SameToon(a, b)
    if type(a) ~= "string" or type(b) ~= "string" then return false end
    a = a:lower():match("^%s*(.-)%s*$")
    b = b:lower():match("^%s*(.-)%s*$")
    if a == "" or b == "" then return false end
    if a == b then return true end
    local af, bf = a:match("^(%S+)"), b:match("^(%S+)")
    return af ~= nil and bf ~= nil and af == bf
end
