-- Data/Professions.lua
-- The rules that turn "which toon am I / which toon is the blacksmith" into
-- per-item routing. Everything here is driven by the game's own item types
-- (GetItemInfoInstant class/subclass), plus the user's role assignments.
--
-- Trade Goods (class 7) subclasses, from the modern client:
--   5 Cloth   6 Leather   7 Metal & Stone   8 Meat & Cooking
--   9 Herb     10 Elemental                 12 Enchanting materials
-- The rest of Trade Goods (e.g. parts, reagents) is "other".
--
-- Professions on Forever (modern client, 1.60.1): the traditional eight.

local _, ns = ...

local Professions = {}

local TRADE_GOODS = 7          -- GetItemInfo class id for trade goods
Professions.TRADE_GOODS = TRADE_GOODS

-- A Trade Goods subclass -> the profession that turns it into something.
-- Used by the router: "this is leather -> the leatherworker toon".
-- Cloth -> Tailoring, Leather -> Leatherworking, Metal -> Blacksmithing,
-- Meat -> Cooking, Herb -> Alchemy, Elemental + Enchanting mats -> Enchanting.
Professions.SUBCLASS_TO_PROF = {
    [5]  = "Tailoring",
    [6]  = "Leatherworking",
    [7]  = "Blacksmithing",
    [8]  = "Cooking",
    [9]  = "Alchemy",
    [10] = "Enchanting", -- elemental used by enchanters (arcane dust etc.)
    [12] = "Enchanting",
}

-- Professions that route materials. The keys are how the player names a toon
-- role, and each routes a Trade Goods subclass (above) plus the matching
-- elixir/scroll/mat bookkeeping. The player picks a toon per key.
Professions.ROLES = {
    { key = "tailoring",      label = "Tailoring",        article = "the tailor" },
    { key = "leatherworking", label = "Leatherworking",   article = "the leatherworker" },
    { key = "blacksmithing",  label = "Blacksmithing",    article = "the blacksmith" },
    { key = "cooking",        label = "Cooking",          article = "the cook" },
    { key = "alchemy",        label = "Alchemy",          article = "the alchemist" },
    { key = "enchanting",     label = "Enchanting",       article = "the enchanter" },
    { key = "bank",           label = "Bank alt",         article = "the bank alt" },
}
Professions.ROLE_BY_PROF = {}
for _, role in ipairs(Professions.ROLES) do
    Professions.ROLE_BY_PROF[role.key] = role
end

-- Which role a Trade Goods subclass belongs to (the reverse of
-- SUBCLASS_TO_PROF, by profession key).
local PROF_KEY = { Tailoring = "tailoring", Leatherworking = "leatherworking",
    Blacksmithing = "blacksmithing", Cooking = "cooking", Alchemy = "alchemy",
    Enchanting = "enchanting" }
Professions.SUBCLASS_TO_ROLE = {}
for sub, prof in pairs(Professions.SUBCLASS_TO_PROF) do
    Professions.SUBCLASS_TO_ROLE[sub] = PROF_KEY[prof]
end

ns.Professions = Professions
