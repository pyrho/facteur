> At the time of this release the addon was called Quartermaster; from 0.26.0 it is Facteur.

# QM-020 — "everyone needs at least X" (release note, 0.20.0)

## What it does
A per-item floor across the account: for item I, every character should hold at least X units.

- **Set it**: right-click any row in `/qm` -> **Everyone needs at least...** -> type a number.
  Empty clears. The Settings page (`/qms`) lists every floor with a per-item Clear and a Clear all.
- **On a normal toon**: the first X units of that item stay in the bags (in bag order, across
  stacks — a stack that straddles the floor is split). The surplus goes **per stack** to the
  characters below the floor, biggest shortfall first; when nobody is short (or the roster runs
  out) the rest goes to the bank alt, exactly as before.
- **Whole stacks**: it moves whole stacks, so a character 4 short of a 6-stack ends at 6. The rule
  is "at least X", never an exact top-up, and it will not burn a bag split just to hit the number.
- **Never on a row that cannot move**: a soulbound item (the mailbox refuses it), a quest item,
  and a row **you** classified yourself are off limits to both the floor and the "Keep N here"
  cap — those keep exactly the verdict they had. `/qm debug`'s `minimums` line ends in
  `skipped=N`, the count of rows the rule left alone.
- **Floor beats cap**: if the same item also has a "Keep N here" cap, the floor wins and the chat
  says so once per item, not once per row.
- **The bank alt is exempt**: it keeps everything, no floor is enforced on it.
- **No Syndicator, no guessing**: with Syndicator absent or broken, the surplus goes to the bank
  alt and the row says `everyone needs N (nobody checked: syndicator off)`. When everyone is
  stocked it says `everyone has N - surplus to the bank`. Both are hints; the verdict still names
  the real destination.

## Where it lives
| Piece | File |
|---|---|
| `ns.db.minPerToon = { [itemID] = N }`, `Judge:SetMinimum/Minimum/ClearMinimum/MinimumCount` | `Logic/Judge.lua` |
| floor arithmetic in `Judge:ApplyKeepCounts` (sets `row.floor`, `sendCount`, `keepCount`) | `Logic/Judge.lua` |
| short-roster query `ns.Synd:Short(itemID, minimum)` (read-only Syndicator) | `Logic/Syndicator.lua` |
| recipient per stack + `row.floorHint` + `Judge:FillLine` chat line | `Logic/Judge.lua` |
| row menu, `QuartermasterMinPrompt`, row hint, settings section | `UI/Main.lua`, `UI/Settings.lua` |
| `/qm debug` `minimums` line | `Logic/Debug.lua` |

## Evidence (tree, before deploy)
17 suite runs, **1199 checks, 0 FAIL**; real Lua 5.1 compile 17/17; `toccheck` 17 files;
MCP lint 0 error / 0 warning; highest upvalue count 38 (`UI/Main.lua`, limit 60).

## In-game acceptance (the player runs these)
Status: **0.20.0 is installed** (backups `.bak-0.19.5`); nothing below has been run in the client
yet — the morning pass has to validate it.
1. `/qm` -> right-click a stack -> **Everyone needs at least...** -> `20`. The row hint says
   `everyone needs 20`; `/qm debug` shows it under `minimums`.
2. With a stack over 20 in the bags, the surplus rows name a character who is short (not just the
   bank alt) — or the bank alt with the `everyone has 20` hint when nobody is.
3. Press Fill mail: the chat names every recipient once (`Fill goes to A, B and the bank alt`).
4. `/qms` -> **Everyone needs** lists the item; Clear removes it; the row hint disappears.
