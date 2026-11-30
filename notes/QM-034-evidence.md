# QM-034 evidence — quest items are never shown (the toggle is gone)

Card: `kanban/cards/QM-034.md`, DB task `t_3c085ba2`. Working tree only: **no deploy, no commit,
no tag, no version bump** (toc and `ns.version` stay **0.23.0**).

Player's line: *"No need for a 'Quest item' toggle, they should never be shown in QM."*

## What changed

| File | Change |
|---|---|
| `src/Quartermaster/UI/Main.lua` | `ShownRows` filters unconditionally: the `ns.db.showQuestItems` read is gone. New local `IsQuestRow(r)` = `row.questItem` (Judge's flag) **or** the scan's own entry mark (`entry.quest ~= nil` / `classID == 12` — the two witnesses `Judge.SkipReason` already uses). `Main.FillMail` (`/qm mail`) now reads `ShownRows(rows)` so the slash path and the window share one list. |
| `src/Quartermaster/UI/Settings.lua` | The `Quest items: shown/hidden` button, its `PaintQuest` label and its `OnClick` are deleted (a comment marks the spot). No other control mentions quests. |
| `Logic/Judge.lua`, `Logic/Scan.lua`, `Logic/Debug.lua` | **Untouched.** `row.questItem`, the `"Quest item"` reason and the `entry.quest` mark stay; `/qm debug` still prints the row as `keep 1x <id> <name> -> ? [Quest item]`. |

Why `IsQuestRow` reads the entry beside the flag: Judge only sets `row.questItem` when the verdict it
produced *is* keep/"Quest item". A **stale saved override** (a quest row the player re-classified
before this rule existed, still in `QuartermasterDB.overrides`) makes that row a `mail`/`vendor` row
with `questItem == nil`; a flag-only filter would put it back on screen and into the Fill. Pinned in
block [2c] and mutant (v).

`ns.db.showQuestItems` is **not** migrated or deleted: an old save keeps the key and nothing reads it
(block [2] writes it by hand and proves the window does not change).

## Suites touched (re-pins, all deliberate)

| Suite | Why |
|---|---|
| `qm016` **[2] re-pinned + extended** | Old check `"[2] Quest items are out of the window … the Settings switch flips it"` described the switch. Now: no quest row/section/count, no row widget, no settings control (case-insensitive "quest"), `showQuestItems = true` by hand changes nothing. Judge-side checks ("still judged", "still flagged") kept unchanged. |
| `qm016` **[2b] new** | A quest item in the bags beside a mail-classified item: summary `1 item … mail 1 (Coppergate 1)`, `Fill mail: Coppergate (1)`, and the player path `Main.FillMail` sends exactly one delivery of the real item (count 3 units). |
| `qm016` **[2c] new** | `SetOverride(questID, "mail", …)`: Judge follows the override (state truth), the window and the Fill still hide it. This is the check that owns `IsQuestRow`'s second witness. |
| `tabs` **[8]**, **[10]** re-pinned | `"[8] the quest switch is on the page"` / toggles → `"[8] no quest switch is on the page any more"` + positive control (`Clear classifications` still drawn); [10]'s bundle now asserts the switch is **absent** beside the bank/keep boxes. |
| `ux1`, `ux2` fixtures | Their keep row was a real quest item kept visible by the old switch. Drawing/selection suites need that row's index, so `1234` is now a **bound trinket** (`Battered Trinket`, class 15, bind) landing on the same keep / "Soulbound" row, sorting before "Soulbound Plate" as the old name did. ux1 `[3b]`'s check renamed (`the bound keep row starts on KEEP`); ux1 `[10]`'s 12 "Quest Things" became 12 bound trinkets (same 12 keep rows, same 58-row bag). **The quest rule itself is pinned only in `qm016`** — these two suites are about drawing, not about quests. |
| `qm017`, `qm018`, `qm019`, `qm021`, `qm029`, `ux4` | Dead `ns.db.showQuestItems = true` writes deleted (their fixtures carry no quest item or read Judge rows directly). No check in them depended on it — all still green unchanged otherwise. |

## Gate (all run in the repo tree, 0.23.0)

- `tools/harness/countall.sh … /c/.../scratch/qm034-gate4.txt` → **24 suites, TOTAL ok=1778 fail=0**
  (QM-033 baseline 1769; +12 qm016 blocks/checks net of the 5 re-pinned away, +3 tabs).
- `tools/harness/check.js` → 20 files ok, **upvalue max 38** (`UI/Main.lua`, unchanged; limit 60).
- `tools/harness/compile51.sh` (real Lua 5.1 via lupa) → **compiled ok=20 FAIL=0**.
- `tools/harness/toccheck.sh` → 20 listed, every one on disk, every `.lua` listed.
- `node tools/mcp-lint.js` → **0 error(s), 0 warning(s), 5 note(s)** across 812 lines, 20 files.

## Mutants — `python3 tools/harness/mutate-qm034.py` → **5 of 5 CAUGHT**

| Mutant | Named FAIL it produces |
|---|---|
| i filter-reversed (`ShownRows` keeps every row) | `FAIL [2] ...and the quest row is not drawn at all` (+11 more) |
| ii toggle-read-restored (`if ns.db.showQuestItems or …`) | `FAIL [2] a hand-written quest-items key brings no quest row back :: 3 items · keep 1 · …` |
| iii dump-hides-the-flag (`Logic/Debug.lua` blanks a quest row's reason) | `FAIL [2] /qm debug still prints the quest item :: no quest row in the dump` |
| iv settings-mentions-quests (a page string says "quest items") | `FAIL [2] no settings control mentions quest items` |
| v entry-mark-ignored (`IsQuestRow` reads only `row.questItem`) | `FAIL [2c] the window still hides the quest row :: 2` |

A mutation script rots: the first (i) pattern was the pre-`IsQuestRow` line and the run printed
`INVALID` — it was repointed at `if not IsQuestRow(r) then` before the 5/5 above.

## Not verified offline

- The in-game look: open `/qm` with a quest item in the bags — no row, no Keep count, no Fill line;
  `/qm debug` still lists it with `[Quest item]`. That check is the player's.
- The Settings page now has one fewer button in the bottom row (Clear at 20,30; Diagnostics/Copy debug
  right-aligned): the stub records no geometry, so the layout gap is eyeballed only.
