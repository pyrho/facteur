# QM-021 (task t_76c96dae) - the floor allocates to every short character

Player report (0.20.0, Amelia Bankerson at the Stormwind mailbox): 26 Basic Campfire Kit (6 + 20
stacks), floor 20, minimums line `Nocturne +14, Brinwen +5`, a manual mail override 279981 -> Nocturne.
Both stacks read `mail -> Nocturne [You set this]`: all 26 to one character.

## Root cause
1. QM-020e made the floor skip every row the player classified, so the mail override ran the whole
   stack -> one toon, ignoring the floor and the other short toon.
2. QM-020b picked ONE short character per surplus stack ("Nth stack -> Nth short") with no cap: a
   toon short 4 got a whole 6-stack. On the bank alt the floor was exempt entirely (keep the lot).

## What the code does now (Logic/Judge.lua, FloorRows / ApplyFloors)
- A floor works per ITEM, not per stack. Rows of a floored item are replaced, in place, by:
  - keep rows for the units that stay (`row.units` when the stack is only partly kept),
  - ONE mail row per recipient (`row.sendCount` = `row.units` = that recipient's share,
    `row.parts = { {entry, count} }` = the bag stacks it is drawn from, `row.fillRank` = order served).
- Units that stay: the first `floor` in bag order; on the bank alt NONE (it is the source).
- Surplus is poured into the short roster in order (biggest shortfall first), each capped at its own
  shortfall. Smallest stacks go out first, so whole stacks leave whole and the fewest are split.
- The roster leaves out the toon you are on AND the bank alt (the bank alt is the fallback sink).
- What nobody claims: not on the bank alt -> mailed to the bank alt (hint `everyone has N - surplus to
  the bank` / `nobody checked: syndicator off`); on the bank alt or with no bank alt set -> stays.
- A floor beats the player's MAIL override (said once per item per session). keep/vendor/auction/look
  overrides, bound and quest rows still skip. If Syndicator cannot answer, the mail override STANDS
  (`floorHint = your mail override stands (floor not checked: syndicator off)`).
- `Judge:FirstDeliveryFrom` turns `row.parts` into one entry per bag stack (split when part of it).
- `Main`: the Fill pile counts the stacks to attach (`#parts`); a tie goes to the lower `fillRank`;
  `GroupRows` totals `row.units`. `/qm debug` prints `row.units` in the `%dx` column. The minimums
  line is untouched.

## The user's case, as the suite pins it (tools/harness/qm021.lua, 57 checks)
bank alt, stacks 6 + 20, floor 20: `mail 14x -> Nocturne` (6 whole + 8 split from the 20),
`mail 5x -> Brinwen` (5 split from the 20), `keep 7x` stays. Press 1 = Nocturne (2 stacks), Send,
press 2 = Brinwen (1 stack, split off the 12 left), press 3 = nothing. Syndicator sees the first Send
because MailCache hooks SendMail / MAIL_SEND_SUCCESS (client addon source, Tracking/MailCache.lua).

## Side note (missing GetItemInfo/GetItemInfoInstant, 100x each per 10-item scan)
Root cause = the bare globals do not exist on 16001 (wow_api_diff). Fixed by t_b8ce2ace (every call
site reads `C_Item.*` first, harness stub is now `C_Item`). With the right name no call is "missing",
so nothing is left to spam. NOT done: a once-per-session availability cache for a client that has
neither name (it would record one miss per call, not one per session). Small, Core-only follow-up.

## Re-pins (rows are no longer one-per-stack for floored items)
qm020a [2] [4] [5] [11] [13] (a straddling stack is a keep row + a mail row), qm020b [1] (Brinwen is
capped at her shortfall of 4, the bank gets 8), ux4 [7] (the hint rides the mail row).

## Mutants (tools/harness/mutate-qm021.py): 16 run, 16 CAUGHT.
