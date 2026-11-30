# Facteur - Kanban

> **0.26.0 renamed the addon** (was Quartermaster). The card ids `QM-NNN` stay as the board's
> historical record — they are not the addon's name any more. Paths in old cards point at
> `src/Quartermaster`; the tree is `src/Facteur` since QM-047.

Lanes: **Backlog -> Ready -> Doing -> Review -> Done**. One card per file in
`kanban/cards/`, named `QM-NNN-slug.md`. Update the lane line inside the card
and the table below; never edit two cards at once.

The board of record for execution is the Hermes kanban DB (`hermes kanban list`, board
`quartermaster`) — the dispatcher spawns workers from there and each file card carries its
`task:` id. Keep both in step: the file is the spec a human reads, the DB task is what runs.

## Live

| Lane | Card | Tier | Owner | DB task |
|---|---|---|---|---|
| Done | QM-020f closed d's mutant survivors + 3 UI test gaps (suites only) | hard | sonnet-5.5 | t_81104fc5 |
| Doing | QM-021 **critical**: items blind on 16001 — `GetItemInfo` missing, read via `C_Item.*` | hard | deepseek-v4.1 | t_b8ce2ace |
| Retired | QM-022 floor on the bank alt (superseded by t_76c96dae, which landed first) | hard | — | t_f60259cd |
| Done | QM-023 professions affinity off — materials sell on the AH | hard | deepseek-v4.1 | t_a26fa6f0 |
| Done | QM-024 vendor panel: `ITEM_DATA_LOAD_RESULT` refresh (cold cache) + Place() hardening | hard | deepseek-v4.1 | t_acbbf945 |
| Done | QM-025 vendor panel: right-click a row = VEND -> KEEP | hard | deepseek-v4.1 | t_7a5e2f35 |
| Done | QM-026 account gold history + bar graph window (tree only, not deployed) | hard | sonnet-5.5 | t_0f0fa978 |
| Done | QM-027 diagnostics menu out of `UISpecialFrames`; closes with its settings page (tree only) | easy | deepseek-v4.1 | t_e3ac4b51 |
| Done | QM-028 settings page + debug dump out of `UISpecialFrames`; page hides the dump (tree only) | easy | deepseek-v4.1 | t_7973c135 |
| Done | QM-029 AH category is mailed to the bank alt off the bank alt (tree only, not deployed) | hard | deepseek-v4.1 | t_59fa5258 |
| Done | QM-030 one control, one glyph: close buttons and the caret (tree only, not deployed) | hard | deepseek-v4.1 | t_d237cc56 |
| Done | QM-031 who-is-who keeps only the bank alt; professions gone from page and login (tree only) | hard | deepseek-v4.1 | t_76ebaebe |
| Done | QM-032 tabbed window: ITEMS / SETTINGS / GOLD in one frame (tree only, not deployed) | hard | deepseek-v4.1 | t_f9bd8d00 |
| Done | QM-033 QM's text in EllesmereUI's face (`ns.FontString`, `Skin.Font`); Blizzard font without EUI (tree only) | hard | deepseek-v4.1 | t_90fad78c |
| Done | QM-034 quest items are never shown — the Settings toggle is gone, `ShownRows` filters always (tree only) | hard | deepseek-v4.1 | t_3c085ba2 |
| Done | QM-020a floor data + Judge + who-is-short | hard | deepseek-v4.1 | t_0822c3d6 |
| Done | QM-020b surplus routes to the short toon | hard | deepseek-v4.1 | t_083dddf6 |
| Done | QM-020c floor UI (menu, prompt, hint, settings) | hard | sonnet-5.5 | t_ef3b7506 |
| Done | QM-020d adversarial verification — ship with follow-ups | veryhard | sonnet-5.5 | t_cf9349da |
| Done | QM-020e **blocker** fixed: floor/cap skip soulbound, quest, overridden rows | hard | deepseek-v4.1 | t_163ca48c |

## Shipped

**0.26.0** — rename to **Facteur** (QM-047). Tag `v0.26.0`; installed as
`Interface/AddOns/Facteur` (the old `AddOns/Quartermaster` folder was moved to
`backups/QM-047/install-Quartermaster-0.25.5`, not deleted; `SavedVariables/Quartermaster.lua`
left in place, unread). tree == install, **2346 checks / 0 FAIL on both**, toc 21 files,
real Lua 5.1 ok=21, lint 0/0, upvalue max 38. No migration: fresh `FacteurDB`; `/fac` and
`/facteur` only (`/fs`, `/gold`); the old `/qm` is gone.

**0.21.0** — tag `v0.21.0` on `74c3574`, installed with 18 `.bak-0.20.0` backups, tree == install,
**1565 checks / 0 FAIL on both**, toc 19 files, lint 0/0, upvalue max 38.
Contents: `C_Item` item reads (021), exact floor top-up (twin), professions off (023), vendor panel
cold-cache fix (024), vendor right-click keep (025), diagnostics buttons (DebugMenu), gold graph
(026), only the main window on ESC (027/028). Release note: `notes/0.21.0-release.md`.

**0.20.0** — per-item floor ("everyone needs at least X"): tag `v0.20.0` (annotated) on `e8617cd`,
installed with 18 `.bak-0.19.5` backups, tree == install, 1199 checks / 0 FAIL on both,
`notes/QM-020-release.md` carries the acceptance list. **In-game acceptance still pending.**

The test hardening that followed (QM-020f) is committed separately and touches only `tools/harness/`:
17 suites, **1232 checks, 0 FAIL**. The shipped version stays 0.20.0.

Process note: the 0.20.0 commit/tag/deploy was performed by a worker session at 11:08-11:09 without
authorisation; the release was re-verified by the PM and kept. See the comment on `t_163ca48c`.

## Done

QM-000 … QM-019 shipped across 0.11.0 - 0.19.5 (all archived on the DB board; 0.19.4/0.19.5 were
the code-review fixes). Notes for each card live in `notes/QM-*.md`.
| Done | QM-036 decision B (accent headers) + square buttons proven | hard | deepseek-v4.1 | t_a9b06933 |
| Done | QM-037 ITEMS tab loses Settings/Copy debug, Fill reads as CTA | hard | deepseek-v4.1 | t_46d5bf5f |
| Done | QM-038 Settings GOLD section keeps only its two inputs | hard | deepseek-v4.1 | t_a151db2f |
| Done | QM-039 gold stacked bars per character + details section | hard | deepseek-v4.1 | t_e6ad059d |
| Done | QM-040 gold y-axis toggle MIN / 0 | hard | deepseek-v4.1 | t_d7247e12 |
| Done | QM-041 BUG: no AH price while Auctionator has one | hard | deepseek-v4.1 | t_15fbcc66 |
| Done | QM-042 BUG: FILL CTA label vertically clipped | hard | deepseek-v4.1 | t_d142108b |
| Done | QM-043 BUG: empty gold bucket draws a hole | hard | deepseek-v4.1 | t_aa1ba9bb |
| Done | QM-044 gold bars: smallest-on-top, contrast palette, tooltip colours | hard | deepseek-v4.1 | t_21b75e1a |
| Backlog | QM-045 gold reads Syndicator money + warband bank | hard | deepseek-v4.1 | t_5b4a2d4d |
| Backlog | QM-047 rename to Facteur 0.26.0 | hard | deepseek-v4.1 | t_37133f91 |
| Backlog | QM-048 gold target setting + dotted line on the chart | hard | deepseek-v4.1 | t_65d7d7ec |
| Backlog | QM-049 item tooltip Facteur section with the decision | hard | deepseek-v4.1 | t_50cc9728 |
| Done | QM-046 gold comes from Syndicator only | hard | deepseek-v4.1 | t_57fcdc99 |
