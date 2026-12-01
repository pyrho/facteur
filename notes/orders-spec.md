# The Orders tab — spec and research (2026-12-01)

An order is what a character **wants**: "T needs N of item X, sourced by the bank alt". This file is
research + design, not an implementation card. Decisions the player must make are at the bottom.

---

## 1. What Facteur can and cannot do — read this first

**Facteur cannot buy.** There is no automation: no key sending, no `BuyItem` calls, no clicks the player
did not make. So "bought from the AH by the Bank Alt" means, concretely:

- Facteur computes **what to buy, how many, and at what price ceiling**;
- the bank alt's window shows it as a **shopping list**, grouped by item, with the stack maths done;
- the player opens the AH and clicks. Facteur never does.

That is not a limitation to work around — an addon that bought at auction would be a ban and a bug.

**Consequence for the UX:** the Orders tab's job is *arithmetic and memory*, not commerce. It must answer
"what am I still short of, and is today's price acceptable?" in one glance, and it must survive a logout.

## 2. What the client already gives us (verified against this client's API index)

| need | API | note |
|---|---|---|
| a recipe's reagents | `C_TradeSkillUI.GetRecipeSchematic(recipeSpellID, isRecraft, recipeLevel?)` → `CraftingRecipeSchematic` | `reagentSlotSchematics[].reagents[].reagentID` / `quantityRequired` |
| is a recipe tracked today | `C_TradeSkillUI.IsRecipeTracked(recipeID, false)` | **the "track recipe" flag is the client's own** |
| toggling it | `C_TradeSkillUI.SetRecipeTracked(recipeID, tracked, false)` | same flag ForeverRecipes' button flips |
| the player's recipes | `C_TradeSkillUI.GetAllRecipeIDs()` | *legacy undocumented global on this client* — probe with `pcall`, fall back to the profession line's list |
| item identity / stack size | `C_Item.GetItemInfo(itemInfo)` → `itemStackCount`, `classID`, `subclassID`, `itemEquipLoc`, `itemMinLevel` | classic stack sizes matter for ammo (see §7) |

**ForeverRecipes is not required.** Its "Track Recipe" is a UI affordance over
`C_TradeSkillUI.SetRecipeTracked`; Facteur reads the same flags. Keep FR out of the dependency graph.

## 3. The design question worth arguing: orders are minimums with a direction

Facteur already has **minimums** ("this character must HOLD at least N of item X", allocated by exact
shortfall, bank alt exempt). An order is the same shape, pointed the other way: "T WANTS N of X, and the
bank alt is the source".

Today's minimums drive: keep-vs-mail per bag row, the `FILL` button's count, and the mail split.

Recommendation: **one table, two numbers per (toon, item)** —

```
ns.db.stock[toonKey][itemKey] = {
  hold    = 20,          -- what the toon must keep (today's minimum)
  order   = 500,         -- what the toon wants the bank alt to supply
  maxUnit = 500,         -- copper per unit the bank alt may pay (nil = no ceiling)
  note    = "arrows",
}
```

`hold` is read exactly as minimums are read today (no behaviour change). `order` feeds the new tab and the
mail-out in the reverse direction. One storage, two questions: "does T have enough?" and "has the bank alt
supplied what T asked for?".

Why not a separate `orders` table: two systems that both decide "how many of item X should T have" will
disagree — that is exactly the mail-ledger vs credit-accumulator mess of QM-060/066, resolved by deleting
one of them. Start with one.

**Migration:** existing minimums become `hold` verbatim; `order` starts nil. No player action required.

## 4. States an order moves through

```
  requested ──(bank alt has enough stock)──▶ ready ──(mailed)──▶ in transit ──(T collects)──▶ filled
      ▲                                       │
      └──────────(stock sold / mailed to someone else)──────────┘
                                  cancelled (player)
```

- **requested** — short by `deficit`; the tab shows what to buy (or what is in the bags already).
- **ready** — the bank alt's bags (or in-transit credits) cover it; one click mails it.
- **in transit** — mail sent; Facteur already models this as **optimistic credit** (QM-066). Reuse it,
  do not write a second in-flight tracker: an order's "in transit" is a credit with a reason attached.
- **filled** — T's own bags reach `order` (measured by the existing scan), or the player marks it done.
- **cancelled** — never auto-deleted: an order the player cancelled is a decision, not garbage.

Partial fill is the normal case for 500 arrows: `sent 200 of 500`, remainder stays `requested` minus what
is already in the mail.

## 5. The tab (UX)

Columns, left to right, grouped by item and summed across toons:

| column | content |
|---|---|
| item | icon + name, `×N` requested in total, per-toon breakdown on the tooltip |
| need | total deficit across open orders |
| have | bank alt bags + in-transit (two numbers, not one — "got 120, 80 in the mail") |
| buy | `deficit − have`, with the stack maths: `400 × arrows = 2 stacks of 200` |
| price | today's AH unit price, age, and **fitness against `maxUnit`**: green inside, red above, `-` unknown |
| cost | `buy × unit`, plus a **total at the bottom of the page** so the bank alt knows the bill |
| actions | `MAIL` (when ready), `CANCEL`, `EDIT` (`order`, `maxUnit`) |

Header: `ORDERS · 3 open · 412 units · est. 14g 20s` and a `+ ORDER` button (item picker by name/id, or
**from a tracked recipe**, §6).

Empty state: "No orders. Ctrl-click a recipe in ForeverRecipes to track it, or add an item by name."

## 6. Recipe orders

Two entry points, one storage:

1. **From a tracked recipe.** Read every `recipeID` where `C_TradeSkillUI.IsRecipeTracked(id, false)` is
   true; `GetRecipeSchematic(id, false)` gives one row per reagent slot with `quantityRequired`. The player
   asks for `craftCount` crafts → each reagent becomes `order = qty * craftCount`, tagged
   `source = "recipe:<id>"` so the tab can group by recipe ("Enchant Bracer — 3 crafts") and the whole group
   can be cancelled together.
2. **Manual.** Pick an item by name or link; `order = N`, optional `maxUnit`.

**Do not** add a recipe picker of our own in v1 — the client already has one, the tracker, and FR already
puts a button on it. Re-reading tracked recipes on `TRADE_SKILL_SHOW`/`TRADE_SKILL_UPDATE` keeps the tab in
sync with what the player tracks.

Caveat to verify in the client: `IsRecipeTracked`/`GetRecipeSchematic` may only answer for recipes of the
**currently open profession** (the track flag is per recipe, but the client caches per skill line). Probe
once, store what answers, and mark a recipe whose schematic cannot be read as `unresolved` rather than
dropping it.

## 7. Edge cases that will bite

- **Ammo / stack caps.** 500 arrows is 3 stacks in a 200 cap era. The `buy` column must say
  `2 stacks of 200 + 100`, and the mail step must respect `MAX_MAIL_STACKS` (12 attachments). An order that
  cannot fit in one mail must be splittable and say so up front.
- **Price unknown.** `maxUnit` set + no quote → the row is **not buyable yet**; it says `no price` and the
  order stays `requested`. Never guess a price into the cost total.
- **Price above ceiling.** Row turns amber with `14s ea > 12s cap`; the cost total excludes it and says
  `1 item over cap`. The player decides.
- **T cannot use it** (a cloth order for a warrior) — allowed. Orders are about stock, not use; do not run
  `CanWear` on them.
- **Recipe changes** (profession patch, reagent swap): a `source = recipe:` order whose schematic no longer
  matches is flagged `recipe changed`, not silently rewritten.
- **The bank alt is T.** Then the order is just a shopping list; skip the mail step entirely.
- **Offline toons.** `hold`/`order` for a toon that has not logged in since this build have no purse/bag
  reading — the tab must show `no readings yet` (the QM-067 rule), never zero.

## 8. Guardrail: a test that Facteur never buys

`tools/harness/orders.lua` must include a **no-automation assertion**: the module's code may call
`C_AuctionHouse.*` / `BuyItem` **only** to read prices, never to transact; grep the built sources for
`BuyItem|PostItem|PlaceBid|StartAuctions` and fail if a hit appears outside a price-reading wrapper.
Same for `SendMail` outside the existing click-driven path.

## 9. Decisions for the player (recommendations in bold)

1. **One `stock` table (`hold` + `order`) or a separate `orders` table?**
   **One.** Two tables that both answer "how many of X should T have" will drift, and the mail/credit fight
   already showed the cost of two ledgers.
2. **Does an order need a price ceiling before it counts as buyable?**
   **Optional, default off.** `maxUnit` is opt-in per order; without it the row shows the cost and lets the
   player judge. A silent default ceiling would hide cheap buys.
3. **Should `FILL` on the Items tab also fill orders (mail bank alt → T)?**
   **Not in v1.** The Items tab fills bags→bank alt; orders fill bank alt→T. Keeping them separate keeps
   the one button whose behaviour is already learned intact. Add an `ORDERS · FILL` button in the new tab.

## 10. Implementation shape (when approved)

- `Logic/Orders.lua` — the model: add/edit/cancel, deficit maths, state machine, stack splitting.
- `Logic/Recipes.lua` — tracked-recipe reading + schematics, cached per session, `unresolved` fallback.
- `UI/Orders.lua` — the tab, built from the same primitives as `Vendor.lua`/`GoldGraph.lua` (skin, physical
  pixels, pooled rows).
- `Logic/Judge.lua` — no change: orders do not vote on bag rows.
- `Tabs.lua` — a fourth tab, `ORDERS`, between ITEMS and SETTINGS.

---

## 11. The purchase loop (player, 2026-12-01) — and the honest limit of "one click"

> "my goal is to be able to easily purchase the required mats in one click, and then send that order to
> another toon for crafting"

The goal is a **loop**, not a list:

```
  T (or a recipe) asks
        │
        ▼
  bank alt: BUY  ──▶ AH open, list staged, stacks counted        (N clicks — see below)
        │
        ▼
  bank alt: SEND TO CRAFTER ──▶ mail: mats + subject "ORDER: <item> ×<crafts>"
        │
        ▼
  crafter: banner "craft ×4 · Enchant Bracer", click CRAFT when done
        │
        ▼
  crafter: RETURN ──▶ mail back to T (or the bank alt)
        │
        ▼
  order: filled  (T's bags reach `order` — measured, not assumed)
```

**"One click" cannot mean "bought".** Facteur is not allowed to purchase: no `BuyItem`, no `PlaceBid`, no
synthetic clicks. Auctionator does not expose a shopping-list command either — its `/atr` subcommands are
`post`, `cancelundercut`, resets, `debug`, `config` (`Source/SlashCmd/Commands.lua:1-14`) and its shopping
UI is XML-only templates with no public entry point. So what a single click *can* do is **stage everything**:

| click | effect |
|---|---|
| `BUY` | opens the AH window, ensures the `Facteur orders` list exists (QM-081), attempts a best-effort `pcall` open of Auctionator's shopping tab, prints one chat line: `Facteur: buy 400 × Arrow (2 stacks of 200)` — **the buying is the player's clicks, one per stack** |
| `SEND TO CRAFTER` | mails the mats to the crafter chosen on the recipe group; subject `ORDER: Enchant Bracer ×4`, body lists every reagent sent and any shortfall |
| `RETURN` (crafter side) | mails the crafted items back to the order's owner and marks the order `filled` |

**Crafting orders travel by mail, not by a shared database.** Mail is the only channel both characters can
see without being online together; the subject is the contract. Facteur parses `ORDER: <item> ×<n>` on
`MAIL_INBOX_UPDATE` and shows it as an incoming request, so the crafter does not have to remember why the
mail arrived.

**Shortfall is normal and must be visible:** if the bank alt could only buy 300 of 400, `SEND TO CRAFTER`
sends 300 and the mail body says `sent 300 of 400 — 100 still on the shopping list`. Never silently mail a
partial order as if it were complete.

**Two-leg tracking reuses the credit model** (QM-066): bank alt → crafter is one credit, crafter → owner is
another. The order is `filled` when the owner's bags reach `order`; the intermediate legs are credits with a
reason, not new ledgers.

