-- Logic/Alts.lua
-- Who each toon is. QM-031: the only role left is the bank alt -- the
-- profession boxes (tailor / leatherworker / blacksmith / cook / alchemist /
-- enchanter) and everything that filled them are gone, because materials sell
-- on the AH (QM-023). Saved account wide. Every decision reads this once.
--
-- Saved variables (never renamed), under QuartermasterDB:
--   roles = { [roleKey] = "Full Name" }   the toon that fills each role
--           (older saves may still carry profession keys; nothing reads them)
--   playerName = "Simple Name"            the current toon (always kept fresh)

local _, ns = ...
local Professions = ns.Professions

local Alts = {}

--- Current toon's name, with the surname when the client will give it.
local function MyName()
    return (ns.PlayerName and ns.PlayerName()) or (ns.Call({ "UnitName" }, "player") or "")
end

--- Full name for a short name, when we can resolve one; else as-is.
local function Full(name)
    if not (type(name) == "string" and name ~= "") then return nil end
    -- Forever: mail/matching use the short one-word name; keep as typed.
    return name
end

--- Load (creating) the roles table.
function Alts:All()
    if type(ns.db.roles) ~= "table" then ns.db.roles = {} end
    return ns.db.roles
end

--- The toon that fills a role, or nil. Never the character playing.
function Alts:Toon(roleKey)
    local name = self:All()[roleKey]
    if type(name) == "string" and name ~= "" then return name end
    return nil
end

--- True when the current toon is the one filling `roleKey`.
function Alts:IsMe(roleKey)
    local name = self:Toon(roleKey)
    return name ~= nil and ns.SameToon(name, MyName())
end

--- Set the toon for a role; empty/nil clears it. True when it took.
function Alts:Set(roleKey, name)
    if not Professions.ROLE_BY_PROF[roleKey] then return false end
    name = Full(name)
    if not name then
        if ns.db.roles then ns.db.roles[roleKey] = nil end
    else
        self:All()[roleKey] = name
    end
    if ns.Main then pcall(ns.Main.Refresh, ns.Main) end
    return true
end

--- Every assigned role as { key, label, article, name }. QM-031: the role list
--- is the bank alt alone, and an empty/missing list is not an error (the page
--- must still build and the callers still get a table).
function Alts:Assigned()
    local list = {}
    local roles = (Professions and Professions.ROLES) or {}
    for _, role in ipairs(roles) do
        local name = self:Toon(role.key)
        if name then
            list[#list + 1] = { key = role.key, label = role.label,
                article = role.article, name = name }
        end
    end
    return list
end

--- The bank alt's name, or nil.
function Alts:Bank()
    return self:Toon("bank")
end

ns.Alts = Alts
