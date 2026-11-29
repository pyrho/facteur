# QM-008 — UX pass 1: group by destination, verdict chip, live totals

Status: harness green (all five suites); **the in-game paste is still owed by the user** (that
closes the card). Version 0.13.0 (toc + `ns.version`). Nothing deployed; the PM deploys.

## What the window is now (`UI/Main.lua`, 620x560, fixed size)

- **Summary bar** under the title, rewritten on every draw:
  `58 items · keep 12 · mail 31 (Coppergate 18, Brigid 13) · AH 4 · vendor 6 · look 5 · ~38g 2s`
  (the line in the card, produced by the 58-stack scenario in `ux1.lua`). It always counts the
  whole bag; with a filter on it adds `· showing N`. The `~` total is AH net (after the 5% cut,
  `Prices:Compare`) + vendor `sellPrice * count`, and is left out when nothing is priced.
- **Sections**: Keep, one `Mail to <toon>` per target (biggest pile first, ties by name), Auction
  house, Vendor, Look, then Muted. Header = fold caret, coloured chip, label, `(count)`. Click folds.
  Fold / mute / filter live in file-local tables — nothing new in `QuartermasterDB`.
- **Rows** (pooled): 16px icon with a quality border, name (+ ` xN`), reason, 44x18 chip.
  Chip: left-click = next verdict (Keep → Mail → AH → Vendor → Look → Keep) through
  `Judge:SetOverride`, shift-left = previous, right-click = the old row menu. One chat line per click
  (`Light Leather -> AH`). Right-click on the row itself is unchanged.
- **Filter row**: 180px name box (live, `OnTextChanged`, no Enter, plain-text match) + five chips
  that mute a verdict. Muted = chip dimmed, rows dimmed (alpha 0.45) and filed under a `Muted`
  header at the end. Nothing is hidden. Typing or folding re-draws from the last scan: no rescan.
- **Empty states** in the content area: `Bags are empty — Rescan` (+ a second line
  `No mailbox open (Fill mail needs one)` while no mailbox is open) and `Nothing matches that filter`.
- **Buttons**: Rescan, `Fill mail: <toon> (N)`, Who is who, Copy debug (the QM-006 dump), and Gold
  (kept, pinned to the right edge; it is not in the card's list but removing it would be a regression).
- `/qm debug` has a new `sections` line (between `verdicts` and `prices`): one count per section in
  display order, `(rows drawn=N)`, folded / muted / filter, and the window's summary line. It reads
  `Main.LayoutInfo()` (what was LAST drawn) and never redraws or rescans.

## Where I departed from the card, and why

1. **`select(9, GetItemInfo(...))` is the equip slot, not the quality.** On Forever
   (`wow_api_search`, flavor forever) `C_Item.GetItemInfo` returns `itemName, itemLink, itemQuality,
   itemLevel, itemMinLevel, itemType, itemSubType, itemStackCount, itemEquipLoc, ...`: quality is the
   3rd return, 9th is `itemEquipLoc`. `Scan` already stores the 3rd as `entry.quality`, so the border
   reads that: no extra item-info call per row, and the tooltip path is untouched. There was no
   "existing quality colour table" in the source; `QUALITY_RGB` is new (poor/common stay a dim hairline).
2. **"Item" = one bag stack** (what a row is), so `58 items` = the card's "58 rows".
3. **MAIL target when a chip lands on Mail**: the item's profession toon (trade goods), else the bank
   alt, else any other configured toon; never the toon you are on. If none exists MAIL is skipped
   in the cycle and chat says so once per session (`no mail target is set, so the chip skips MAIL...`).
4. **Fill mail fills the first Mail section** (the biggest pile), and `/qm mail` now goes through the
   same function. Before, both used `Judge:FirstDelivery()` = first target in bag order, which would
   disagree with the button label and the top section. Guards are unchanged: `Mail:Fill` refuses
   without a mailbox / in combat / to yourself, and its reason is printed; the bags are re-read at
   click time. The label count is stacks in that pile; one mail holds 12 (tooltip says so).
5. **`No mailbox open (Fill mail needs one)`** is in the content area only on the empty-bag state; with
   items, the Fill mail button dims and its tooltip carries the line. A permanent grey line over every
   list seemed worse than the button dimming. Easy to move if you want it on screen.
6. `REASON_W` 138 → 200 (the window is 180px wider; AH reasons like `AH 14s 82c (78c ea, 3h, other AH)`
   fit now). Title is plain `Quartermaster`; the counts moved to the summary bar.
7. Rows inside a section are sorted by name, then bag/slot, so a row keeps its place while its
   neighbours change. (The old list was bag order within each verdict.)
8. `MAIL_CLOSED` (exists on Forever, `wow_api_event_search`) is registered next to `MAIL_SHOW` so the
   Fill mail button and the empty state follow the mailbox.

## Evidence (all run from `tools/harness`, `NODE_PATH` = the scratch `luacheck/node_modules`)

    node check.js $REPO                                  14 ok, 0 failed   (Lua 5.1 parse)
    node run.js $REPO harness.lua                        48 PASS, 0 failure(s)
    node run.js $REPO harness.lua autocomplete.lua       85 PASS, 0 FAIL
    node run.js $REPO harness.lua debug.lua              101 PASS, 0 failure(s)
    node run.js $REPO harness.lua mailmoney.lua          58 PASS, 0 failure(s)   (QM-007, untouched)
    node run.js $REPO harness.lua ux1.lua                149 PASS, 0 failure(s)  (new, QM-008)

`ux1.lua` maps to the card's six evidence items: (1) sections + counts + summary on an 8-item,
4-verdict bag and on the 58-stack bag; (2) folding, a full Refresh while folded, unfolding;
(3) chip → `SetOverride` args, item moves section, shift goes backwards, MAIL skipped with no role /
with only your own toon as a role, notice said once; (4) `linen` leaves exactly the 2 matching rows,
clearing restores, typing does not rescan, mute chips; (5) empty bag + no mailbox, both strings, plus
the filter string; (6) every frame created is a descendant of the window, `EscClose` registered
(menu after window), window 620x560, content 592 wide. Also: Copy debug runs `ns.Debug.Run`, Fill mail
fills only the first section's stacks, `/qm debug` reports the sections.

Mutation check (the suite broken on purpose, `tools/harness/mutate-ux1.sh`): 18 one-line mutants of
`Main.lua`, 18 caught (cycle order, mail not skipped, filter ignored, fold ignored, piles sorted
wrong, summary count renamed, muted rows not dimmed, mailbox line gone, shift ignored, override never
set, Fill mail on the wrong pile, common items coloured, chip colour wrong, old window size, no price
total, typing rescans, empty-bag line gone, chip right-click cycles). One first draft of the
quality mutant survived because it did not touch the code path the test reads; replaced and caught.
`mutate-ux1-debug.sh`: dropping the `sections` line fails 9 checks in `ux1.lua` and 5 in `debug.lua`.

Lint (`wow_lua_lint`, flavor forever, scratch copy of `tools/mcp-lint.js`, output
`notes/lint-forever-qm008.txt`; `notes/lint-forever.txt` left alone): 0 errors, 0 warnings across the
14 files; the only notes are `global-frame-name` (every frame name is `Quartermaster...`-prefixed).
APIs that are new in this file and were checked against the Forever index: `IsShiftKeyDown`,
`Button:RegisterForClicks`, `EditBox:SetFontObject / SetTextInsets / HasFocus / SetAutoFocus`,
`ScrollFrame:UpdateScrollChildRect`, event `MAIL_CLOSED`.

## Files touched (pre-change copies in `backups/QM-008/`, excluded from git)

| File | Change | Backup |
|---|---|---|
| `src/Quartermaster/UI/Main.lua` | the whole feature | `src/UI/Main.lua.bak` |
| `src/Quartermaster/Logic/Debug.lua` | `Sections()` + one line in `SECTIONS` (QM-007's file; patched after its mtime went quiet) | `src/Logic/Debug.lua.bak` |
| `src/Quartermaster/Core/Core.lua` | `ns.version` 0.12.2 → 0.13.0 | `src/Core/Core.lua.bak` |
| `src/Quartermaster/Quartermaster.toc` | `## Version` 0.12.2 → 0.13.0 | `src/Quartermaster.toc.bak` |
| `tools/harness/debug.lua` | `sections   :` added to the header list; the "15 chat lines" check now derives from it | `harness/debug.lua.bak` |
| `tools/harness/README.md` | documents `ux1.lua` | `harness/README.md.bak` |
| `tools/harness/ux1.lua`, `mutate-ux1*.sh`, `notes/lint-forever-qm008.txt` | new | — |

`UI/Main.lua` also carries QM-001's gold-slash hunk and QM-006's `/qm debug` slash hunk (uncommitted
before this card), so it is **not committed**; same for Debug.lua (untracked). The PM commits the tree.

## Still unproven (needs the client)

- The look: row/header spacing, chip legibility, the em dash in `Bags are empty — Rescan` and the
  middle dot in the summary (both written as UTF-8 escapes; Forever's default font should have
  them — if a box shows instead, `DOT` / `DASH` at the top of `Main.lua` are the two constants to swap).
- Whether `GameFontNormalSmall` fits ~95 characters of summary in 588px with 4+ mail targets (it does
  not wrap; the tail, i.e. the `~` total, would clip first).
- Chip click feel under EllesmereUI's skin, and the filter box taking keyboard focus.

## In-game acceptance (the user's)

1. `/reload`, `/qm`: the summary line and the sections, in order.
2. Click one chip twice (e.g. Keep → Mail → AH); the item moves sections each time.
3. Paste `/qm debug` (or press **Copy debug** in the window): it now has a `sections` line.
