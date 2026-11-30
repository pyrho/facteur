# Quartermaster - Kanban

Lanes: **Backlog -> Ready -> Doing -> Review -> Done**. One card per file in
`kanban/cards/`, named `QM-NNN-slug.md`. Update the lane line inside the card
and the table below; never edit two cards at once.

The board of record for execution is the Hermes kanban DB (`hermes kanban list`, board
`quartermaster`) — the dispatcher spawns workers from there and each file card carries its
`task:` id. Keep both in step: the file is the spec a human reads, the DB task is what runs.

## Live

| Lane | Card | Tier | Owner | DB task |
|---|---|---|---|---|
| Doing | QM-020f close d's mutant survivors + 3 UI test gaps | hard | worker (sonnet-5.5) | t_81104fc5 |
| Done | QM-020a floor data + Judge + who-is-short | hard | deepseek-v4.1 | t_0822c3d6 |
| Done | QM-020b surplus routes to the short toon | hard | deepseek-v4.1 | t_083dddf6 |
| Done | QM-020c floor UI (menu, prompt, hint, settings) | hard | sonnet-5.5 | t_ef3b7506 |
| Done | QM-020d adversarial verification — ship with follow-ups | veryhard | sonnet-5.5 | t_cf9349da |
| Done | QM-020e **blocker** fixed: floor/cap skip soulbound, quest, overridden rows | hard | deepseek-v4.1 | t_163ca48c |

## Shipped

**0.20.0** — per-item floor ("everyone needs at least X"): tag `v0.20.0` (annotated) on `e8617cd`,
installed with 18 `.bak-0.19.5` backups, tree == install, 1199 checks / 0 FAIL on both,
`notes/QM-020-release.md` carries the acceptance list. **In-game acceptance still pending.**

Process note: the 0.20.0 commit/tag/deploy was performed by a worker session at 11:08-11:09 without
authorisation; the release was re-verified by the PM and kept. See the comment on `t_163ca48c`.

## Done

QM-000 … QM-019 shipped across 0.11.0 - 0.19.5 (all archived on the DB board; 0.19.4/0.19.5 were
the code-review fixes). Notes for each card live in `notes/QM-*.md`.
