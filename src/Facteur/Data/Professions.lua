-- Data/Professions.lua
-- The item-class data the verdicts read, plus the one role the settings page
-- still asks for.
--
-- QM-031: the profession roles are gone. QM-023 already removed the
-- material -> profession route (materials sell on the auction house), so there
-- is no "which toon is the blacksmith" question left; the who-is-who is the
-- bank alt alone. ns.db.roles keeps its `bank` key, and older profession
-- entries are LEFT in the saved table -- nothing reads them any more.
--
-- Trade Goods (class 7) subclasses, from the modern client:
--   5 Cloth   6 Leather   7 Metal & Stone   8 Meat & Cooking
--   9 Herb     10 Elemental                 12 Enchanting materials

local _, ns = ...

local Professions = {}

local TRADE_GOODS = 7          -- GetItemInfo class id for trade goods
Professions.TRADE_GOODS = TRADE_GOODS

-- The roles the settings page offers. QM-031 cut this list to the bank alt:
-- the mail target, the gold rule and the AH destination all read it, and
-- Alts:Set refuses any key that is not here.
-- QM-092 brings back ONE named role -- the enchanter -- because the player
-- asked for a Disenchant category: a `disenchant` row is mailed to that toon
-- when it is not the one playing, exactly like an auction row to the bank alt.
-- It is one role, not QM-031's profession list.
Professions.ROLES = {
    { key = "bank",           label = "Bank alt",         article = "the bank alt" },
    { key = "enchanter",      label = "Enchanter",        article = "the enchanter" },
}
Professions.ROLE_BY_PROF = {}
for _, role in ipairs(Professions.ROLES) do
    Professions.ROLE_BY_PROF[role.key] = role
end

ns.Professions = Professions
