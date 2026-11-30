-- Core/Core.lua
-- A shared namespace and small helpers. Everything game-facing is wrapped
-- so one bad call never stops the addon.

local _, ns = ...

ns.version = "0.21.0"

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

-- What ns.Call swallowed, so a silent nil can be found afterwards (/qm debug).
-- `errors` counts calls that threw, `missing` counts calls whose API does not
-- exist on this client; `ring` keeps the last CALL_RING distinct failures and
-- `missingNames` how often each absent API was asked for. Bounded on purpose:
-- a call that fails every frame must not grow memory.
local CALL_RING = 10
local MISSING_MAX = 30
local stats = { errors = 0, missing = 0, ring = {}, missingNames = {}, missingCount = 0 }
local muted = 0   -- > 0 while ns.Silent runs: those calls are not counted

-- "C_Foo.Bar" / "A|B" fallback list / "<function>" - what to call the failed
-- thing in a report. (Never "|": it is a chat escape character.)
local function Label(path)
    if type(path) == "string" then return path end
    if type(path) == "table" then
        local parts = {}
        for _, p in ipairs(path) do parts[#parts + 1] = tostring(p) end
        return table.concat(parts, "/")
    end
    return "<function>"
end

-- The first stack line that is not this file, i.e. who called ns.Call.
-- debugstack() exists on Forever (wow_api_diff: callable as a global); its
-- text format is NOT documented, so this only trims and never parses.
local function CallerOf()
    local fn = rawget(_G, "debugstack")
    local text
    if type(fn) == "function" then
        local ok, s = pcall(fn, 1)
        if ok then text = s end
    end
    if type(text) ~= "string" then return nil end
    for line in text:gmatch("[^\r\n]+") do
        if not line:find("Core[\\/]Core%.lua") and not line:find("^%[C%]") then
            line = line:gsub("Interface[\\/]AddOns[\\/]Quartermaster[\\/]", "")
            return line:sub(1, 120)
        end
    end
    return nil
end

local function NoteFailure(path, msg)
    if muted > 0 then return end
    stats.errors = stats.errors + 1
    local label = Label(path)
    local text = tostring(msg):gsub("[\r\n]+", " "):sub(1, 200)
    local last = stats.ring[#stats.ring]
    if last and last.path == label and last.msg == text then
        last.n = last.n + 1
        return
    end
    local okWhere, where = pcall(CallerOf)
    stats.ring[#stats.ring + 1] = { path = label, msg = text, n = 1,
        where = okWhere and where or nil }
    if #stats.ring > CALL_RING then table.remove(stats.ring, 1) end
end

local function NoteMissing(path)
    if muted > 0 then return end
    stats.missing = stats.missing + 1
    local label = Label(path)
    local seen = stats.missingNames[label]
    if seen then
        stats.missingNames[label] = seen + 1
    elseif stats.missingCount < MISSING_MAX then
        stats.missingNames[label] = 1
        stats.missingCount = stats.missingCount + 1
    end
end

--- { errors, missing, ring = {{path,msg,n,where}...oldest first}, missingNames }
function ns.CallStats() return stats end

-- Run fn(...) in a pcall without counting its ns.Call failures. /qm debug
-- reads the addon's own state through this so that looking at the counters
-- never moves them. Returns pcall's results.
local function Unmute(ok, ...)
    muted = muted - 1
    return ok, ...
end
function ns.Silent(fn, ...)
    muted = muted + 1
    return Unmute(pcall(fn, ...))
end

-- The function a path names, or nil. A list is tried in order (modern, then
-- legacy); a function is used as is.
local function Lookup(path)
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
    return fn
end

-- pcall's results come straight through as varargs, so a nil in the middle of
-- GetItemInfo's returns keeps its position (a packed table would lose it).
local function Done(path, ok, ...)
    if not ok then
        NoteFailure(path, (...))
        return nil
    end
    return ...
end

local function Call(path, ...)
    local fn = Lookup(path)
    if not fn then
        NoteMissing(path)
        return nil
    end
    return Done(path, pcall(fn, ...))
end
ns.Call = Call

-- Same guard, but the caller learns whether it threw: ok, results... (ok is
-- false with the message when the call threw or the API is absent).
local function DonePC(path, ok, ...)
    if not ok then
        NoteFailure(path, (...))
        return false, (...)
    end
    return true, ...
end

function ns.PCall(path, ...)
    local fn = Lookup(path)
    if not fn then
        NoteMissing(path)
        return false, "missing"
    end
    return DonePC(path, pcall(fn, ...))
end

-- Seconds on the client's clock (GetTime), 0 when it is not there. Used to
-- stamp scans and mail attempts so /qm debug can say how old they are.
function ns.Now()
    local fn = rawget(_G, "GetTime")
    if type(fn) ~= "function" then return 0 end
    local ok, t = pcall(fn)
    return (ok and tonumber(t)) or 0
end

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
ns.SKILLLINE_ROLE = SKILLLINE_ROLE   -- /qm debug lists the ids it finds against this

function ns.MyProfessions()
    local out = {}
    local ok = pcall(function()
        if type(GetProfessions) ~= "function" then return end
        local profs = { GetProfessions() }
        for _, index in ipairs(profs) do
            if index then
                -- GetProfessionInfo: name, texture, rank, maxRank, numSpells,
                -- spellOffset, skillLine, ... (client proof: Blizzard_Professions/
                -- Camelot/Blizzard_ProfessionsFrame.lua:48). Naming six locals put
                -- spellOffset in the skillLine slot, so no role ever matched and
                -- "Use this toon's skills" silently filled nothing (0.19.4).
                local name, icon, rank, maxRank, _, _, skillLine =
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
