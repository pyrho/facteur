-- tools/harness/fixtures/qm202-corpus.lua -- QM-202: the differential corpus.
--
-- A pure data chunk (no functions, no globals): run.js hands it to the suite as
-- `FIXTURES["qm202-corpus.lua"]` because fengari has no io.open. The suite
-- `load()`s it, calls it once, and drives both deciders from exactly this table.
--
-- Where the corpus comes from: the player's /fac debug of 2026-12-10 on
-- 0.29.33 (Brinwen Stonecursed, 44 hunter, bank alt Amelia Bankerson) -- the
-- 8544 bandages, the 279981 campfire kits, the Clamette stack, the juice, the
-- potions Amelia mailed, the set pauldrons, the quest item and the BoP bag --
-- extended with the arrangements the card asks for: the bank alt as the
-- playing toon, a `keep` with no floor, a `vendor` with a floor, a stack
-- holding EXACTLY its floor (the Clamette 20 of 20), a `keep` override on a
-- toon under its floor (the juice, 5 against 20), and a straddling pair of
-- stacks run in both orders.
--
-- `stacks` is the item's COMPLETE bag: counts in bag/slot order. The old
-- decider is a per-row pass whose `seen[]` counts across the rows it is handed,
-- so handing it the 12-stack alone would judge an item the player holds 32 of
-- as "keep 12". Every case therefore carries every stack of its item, and the
-- two orders are two cases (the card's "both orders").
--
-- `expect` is the CLASS the case is asserted to fall in, never the result:
--   "agree"  -- the decision must be identical (the must-AGREE classes)
--   "model"  -- the decision must differ, and `model` names which documented
--               line of notes/model-v2.md is responsible (the harness checks
--               the OBSERVED difference has that shape; a class that silently
--               stops differing fails, so no class can go vacuous)
--   "qm200"  -- the decision must AGREE and the old row must carry QM-200's
--               own "<...> (you set keep)" annotation the new answer does not
--   "split"  -- the decision must AGREE and the old pass must state the split
--               across more than one row (the quantity-split wording)
return {
    -- The two toons the player's dump names. The bank alt is also played as a
    -- toon in one case (A4): the sink owns everything it is given.
    toons = { player = "Brinwen Stonecursed", bank = "Amelia Bankerson" },

    -- What the fake client cache answers for each id: the fields Scan reads.
    -- sellPrice is the vendor's unit price (0 = the vendor refuses it, which
    -- is what Scan turns into `noValue`).
    items = {
        [8544]   = { name = "Mageweave Bandage",       classID = 0,  subclassID = 7, ilvl = 1,  quality = 1, sellPrice = 5,  maxStack = 20 },
        [279981] = { name = "Basic Campfire Kit",      classID = 0,  subclassID = 0, ilvl = 1,  quality = 1, sellPrice = 0,  maxStack = 20 },
        [16971]  = { name = "Clamlette Surprise",      classID = 0,  subclassID = 0, ilvl = 45, quality = 1, sellPrice = 4,  maxStack = 20 },
        [1645]   = { name = "Moonberry Juice",         classID = 0,  subclassID = 0, ilvl = 35, quality = 1, sellPrice = 6,  maxStack = 20 },
        [3928]   = { name = "Superior Healing Potion", classID = 0,  subclassID = 0, ilvl = 45, quality = 1, sellPrice = 25, maxStack = 5 },
        [1710]   = { name = "Greater Healing Potion",  classID = 0,  subclassID = 0, ilvl = 35, quality = 1, sellPrice = 40, maxStack = 5 },
        [9842]   = { name = "Banded Pauldrons",        classID = 4,  subclassID = 4, ilvl = 30, quality = 2, sellPrice = 22,
                     maxStack = 1, equipLoc = "INVTYPE_SHOULDER", bindType = 2 },
        [268824] = { name = "The Friz Special",        classID = 12, subclassID = 0, ilvl = 1,  quality = 1, sellPrice = 0,  maxStack = 1 },
        [211527] = { name = "Cozy Sleeping Bag",       classID = 15, subclassID = 0, ilvl = 1,  quality = 2, sellPrice = 0,
                     maxStack = 1, bindType = 1 },
    },

    cases = {
        -- ================================================== must-AGREE classes
        -- A1 bound: the mailbox refuses it; old says the client's own word.
        { id = 1, klass = "bound", item = 211527, stacks = { 1 }, expect = "agree",
          note = "bound non-equippable (BoP)" },

        -- A2 quest: it stays, whatever the route or the floor says.
        { id = 2, klass = "quest", item = 268824, stacks = { 1 }, expect = "agree",
          note = "quest item" },

        -- A3 equip-set: never handled. Also bound, so the old row prefixes the
        -- bind word -- a WORDING difference the decision comparison ignores.
        { id = 3, klass = "equip-set", item = 9842, stacks = { 1 }, set = "Holy", expect = "agree",
          note = "soulbound set piece" },

        -- A4 the bank alt as the playing toon: the sink keeps the lot and mails
        -- nothing, and its own floor is not a quantity (bags 1, floor 20 -- the
        -- resolver prints what it KEEPS, not the floor).
        { id = 4, klass = "bank alt", item = 211527, stacks = { 1 }, toon = "Amelia Bankerson",
          bank = "Amelia Bankerson", floor = 20, expect = "agree",
          note = "bank alt playing, its own floor 20, bags 1" },

        -- A5 a `keep` with NO floor: the veto binds, nothing travels.
        { id = 5, klass = "keep-no-floor", item = 8544, stacks = { 5 }, expect = "agree",
          override = { verdict = "keep" }, note = "keep override, no floor" },

        -- A6 plain consumable, no floor and no override. The mail and bank
        -- numbers are supplied (3 in the mail, 40 on the bank alt) to prove they
        -- are CARRIED and never summed into the quantity. (Id 6 is asserted by
        -- the suite's carried-numbers invariant -- keep the id stable.)
        { id = 6, klass = "plain", item = 1645, stacks = { 7 }, expect = "agree",
          synd = { bank = 40, mail = 3 }, note = "plain vendor item, no floor, no override" },

        -- A7 `Sent here by` (QM-100) with no floor, on an item with no vendor
        -- value: the automatic call is mail, so both deciders suppress it and
        -- the row keeps. (The vendor-valued variant is B6, and it DIFFERS.)
        { id = 7, klass = "sent-here", item = 279981, stacks = { 5 }, sent = { from = "Amelia Bankerson" },
          expect = "agree", note = "bank alt mailed it here, no floor" },

        -- A8 EXACTLY at the floor (the card's seed row): 20 Clamettes, floor 20.
        -- Nothing is surplus and nobody is short, so both deciders keep the lot
        -- and the item is never named as a demand -- the boundary the corpus was
        -- missing (an off-by-one "one extra when have == want" must not show up
        -- as a phantom demand here).
        { id = 8, klass = "at-floor", item = 16971, stacks = { 20 }, floor = 20, expect = "agree",
          note = "floor 20, bags exactly 20" },

        -- =========================================== expected: model (decisions)
        -- B1 `vendor` override + floor: the old cap pass skips an override row
        -- outright, so the player's veto is also read as "and sell the lot".
        { id = 9, klass = "model", model = "qty", item = 1645, stacks = { 32 }, floor = 20,
          override = { verdict = "vendor" }, expect = "model", note = "vendor override + floor 20, bags 32" },

        -- B2 `mail` override + floor: same skip, one route over -- the whole
        -- stack goes to Amelia instead of the surplus.
        { id = 10, klass = "model", model = "qty", item = 1710, stacks = { 32 }, floor = 20,
          override = { verdict = "mail", to = "Amelia Bankerson" }, expect = "model",
          note = "mail override + floor 20, bags 32" },

        -- B3 `auction` override + floor: same skip again. The old row also
        -- carries the bank alt as a sendee; the resolver names no destination
        -- for a local route (the caller's bank posts), so only qty differs.
        { id = 11, klass = "model", model = "qty", item = 16971, stacks = { 32 }, floor = 20,
          override = { verdict = "auction" }, expect = "model", note = "auction override + floor 20, bags 32" },

        -- B4 a toon UNDER its floor: old tells it "Keep 20 here" on 19 units;
        -- the resolver keeps what is there and names the shortfall.
        { id = 12, klass = "model", model = "short", item = 279981, stacks = { 19 }, floor = 20,
          expect = "model", note = "floor 20, bags 19" },

        -- B5 the same shortfall with the player's keep on it (the card's seed:
        -- two stacks of 5 against a floor of 20).
        { id = 13, klass = "model", model = "short", item = 3928, stacks = { 5, 5 }, floor = 20,
          override = { verdict = "keep" }, expect = "model", note = "floor 20, two stacks of 5, keep override" },

        -- B6 the QM-100 ledger against an AUTOMATIC route. The old ledger sits
        -- above the whole ladder, so the potion Amelia mailed here is kept; the
        -- resolver's ledger suppresses MAIL only, so the ladder's vendor answer
        -- stands. The model note says the ledger "never decides a quantity" and
        -- "does not overrule a route" -- this is what that costs in the field.
        { id = 14, klass = "model", model = "ledger", item = 1710, stacks = { 5 },
          sent = { from = "Amelia Bankerson" }, expect = "model",
          note = "bank alt mailed the potions here, no floor -- old keeps, new vendors" },

        -- B7 the floor's surplus follows the ROUTE now. The old cap pass always
        -- mailed the surplus to the bank alt whatever the row was going to be
        -- sold to; the resolver keeps the floor and lets the automatic `vendor`
        -- act on the surplus 12. Same quantities, different destination of the
        -- extra -- the one change in this corpus the player should confirm.
        { id = 15, klass = "model", model = "surplus", item = 8544, stacks = { 20, 12 }, floor = 20,
          expect = "model", note = "floor 20, bags 32 -- old mails the surplus home, new sells it" },

        -- B8 the card's juice seed: a `keep` override on a toon UNDER its floor
        -- (5 of 20). Same shape as B4/B5 -- old "Keep 20 here (you set keep)",
        -- new "Keep 5, short 15" -- the third instance of the short class.
        { id = 16, klass = "model", model = "short", item = 1645, stacks = { 5 }, floor = 20,
          override = { verdict = "keep" }, expect = "model",
          note = "keep override + floor 20, bags 5 -- short 15" },

        -- ================================= expected: quantity split (wording)
        -- C1/C2 a straddling pair on an item the ladder MAILS: old keeps the
        -- first stack up to the limit and mails the rest of the second, one
        -- sentence per row; the resolver answers the ITEM once. Same numbers,
        -- both orders.
        { id = 17, klass = "split", item = 279981, stacks = { 20, 12 }, floor = 20, expect = "split",
          note = "floor 20, bags 32 as 20+12" },
        { id = 18, klass = "split", item = 279981, stacks = { 12, 20 }, floor = 20, expect = "split",
          note = "floor 20, bags 32 as 12+20" },

        -- ================================ expected: QM-200 (the annotation)
        -- C3/C4 the player's own case: keep + floor. QM-200 landed in this tree,
        -- so both deciders mail the surplus 12 -- the only trace of the old
        -- model is the row's "(you set keep)" word, plus the split above.
        { id = 19, klass = "qm200", item = 8544, stacks = { 20, 12 }, floor = 20,
          override = { verdict = "keep" }, expect = "qm200",
          note = "keep override + floor 20, bags 32 as 20+12" },
        { id = 20, klass = "qm200", item = 8544, stacks = { 12, 20 }, floor = 20,
          override = { verdict = "keep" }, expect = "qm200",
          note = "keep override + floor 20, bags 32 as 12+20" },
    },
}
