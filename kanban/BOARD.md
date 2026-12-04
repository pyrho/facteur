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

## State — 2026-12-03 (PM sync)

One card is live (QM-091, below). DB board: 77 done / 22 archived, 1 ready. Tree and game install
are both **0.27.3** (`diff -rq -x '*.bak*' -x backups` empty), `git status` clean apart from the
untracked `scratch/`, last tag `v0.27.3-harness`. Every card in the tables below was verified by the
PM at close (gate re-run, not the worker's report).

## Live

| Lane | Card | Tier | Owner | DB task |
|---|---|---|---|---|
| Doing | QM-092 (Logic): Enchanter role + a `disenchant` verdict priced from Auctionator | hard | deepseek-v4.1 | t_a4448601 |
| Shipped | QM-091: the AH pile merges into "Mail to &lt;bank alt&gt;" — **0.27.4, deployed** (install gate 4813/0, tag `v0.27.4`) | hard | deepseek-v4.1 | t_5db1ba9b |
| Done | QM-092 (Logic): Enchanter role + `disenchant` verdict priced from Auctionator — verified (4877/0, mutants 5/5), committed, ships in 0.28.0 with QM-093 | hard | deepseek-v4.1 | t_a4448601 |
| Done | QM-093 (UI): the Disenchant category — verified (disenchant.lua 98/0, mutants 6/6), **self-committed `029a1d6`** (violation audited + kept), ships in 0.28.0 | hard | deepseek-v4.1 | t_b132b7b8 |
| Done | QM-099 (bug): projection geometry + 7-day floor — verified scoped (goldprojection 156/0, mutants 21/21), **uncommitted**, ships in 0.28.0 | hard | deepseek-v4.1 | t_5186b05a |

## Backlog (spec'd, not dispatched)

| Lane | Card | Tier | Owner | DB task |
|---|---|---|---|---|
| Backlog | QM-090 **gate**: `countall.sh` answers `TOTAL ok=0 fail=0` and exit 0 when `NODE_PATH` is gone — a zero-check run must be RED | easy | — | not created — awaiting PM go |

## Queued — the Disenchant release

| Lane | Card | Tier | Owner | DB task | Gated by |
|---|---|---|---|---|---|
| Todo | QM-092 (Logic): Enchanter role + a `disenchant` verdict priced from Auctionator — sell vs DE | hard | deepseek-v4.1 | t_a4448601 | QM-091 |
| Todo | QM-093 (UI): the Disenchant category — chip, section, settings box, tooltip | hard | deepseek-v4.1 | t_b132b7b8 | QM-091, QM-092 |
| Todo | QM-094 (UI): the AH helper panel beside `AuctionHouseFrame` — post list, drag to pick up, recategorize | hard | deepseek-v4.1 | t_799a71c3 | QM-093 |
| Todo | QM-095 (bug): a highlighted row clips its text — measure the rects first | hard | deepseek-v4.1 | t_1b4dc725 | QM-093 |
| Todo | QM-096 (bug): the floor's "short:" list names the bank alt — exclude him from the roster, keep him as the sink | easy | deepseek-v4.1 | t_fac5cc0e | QM-092 |
| Todo | QM-097 (bug): an under-supplied floor water-fills — 30 units over 3 toons is 10/10/10, not 20/10/0 | hard | deepseek-v4.1 | t_386f47a4 | QM-096 |
| Todo | QM-098 (feat): low-stock notice for floored items — window line, settings shortfall column, debug | hard | deepseek-v4.1 | t_5450e69d | QM-097 |
| Todo | QM-100 (feat): never send back — a sent-item ledger so Y keeps what the bank alt mailed it | hard | deepseek-v4.1 | t_5be96e28 | QM-098 |
| Todo | QM-101 (bug): the floor names a shortfall a keep override blocks — report the blocker | hard | deepseek-v4.1 | t_4f5982f2 | QM-100 |
| Todo | QM-102 (bug): the row says "Soulbound", the tooltip says "BoP" — one word per item, chosen from bindType | easy | deepseek-v4.1 | t_093a2101 | QM-101 |
| Todo | QM-103 (bug): Fill attaches soulbound items — DeliveryTo guards only `disenchant`, Mail.lua none | hard | deepseek-v4.1 | t_bb9f4232 | QM-102 |
| Todo | QM-099 (bug): the projection line ends at the crossing, not the axis edge; the chart always shows ≥7 days ahead | hard | deepseek-v4.1 | t_5186b05a | QM-092 |

Release plan: **QM-091 → 0.27.4** (section grouping alone), **QM-092 + QM-093 → 0.28.0** (one new
category, routing + draw together). One release, one behaviour class.

Baseline taken at the 2026-12-03 session start: **47 suites, TOTAL ok=4803 fail=0**, 2m39s
(`tools/harness/countall.sh` against `src/Facteur`). The first attempt printed every suite as
`ok=0 fail=0` and still exited 0 — the `luacheck` `node_modules` had been pruned out of scratch.
That hole is QM-090; the evidence is in `notes/QM-090-gate-zero.md`.

## Shipped — the 0.26.x / 0.27.x ladder

**0.28.2** — the chart-and-settings batch: QM-108 the projection-wide x-axis is a per-character switch (off by
default, only an explicit true extends it), QM-109 the Settings "Everyone needs" list is a 5-row scrollable
window with a counted header instead of three rows and "clear one to see the next", QM-110 every y-axis label
wears one measured box clamped to the gutter (was a hardcoded 60) with the page clipping its children,
QM-111 PROJ+AXIS fold into one `ETA` chip with a one-time migration and the target rule moved to 6/4 dashes.
Tagged export: **5467/0** on 48 suites, sweep **71 scripts, 420 caught, 0 survived, 0 invalid**; install
re-gated with the tag's harness. Tag `v0.28.2`, pushed.

**0.28.1** — the floor-and-truth batch: QM-097 an under-supplied floor water-fills (30 units over 3 toons
is 10/10/10), QM-098 low-stock notice (`LOW STOCK · 1 item · 30 short`, unknown never reads as fine),
QM-100 a sent-item ledger so a toon keeps what the bank alt mailed it, QM-101 a keep override reports the
blocker instead of a phantom shortfall, QM-102 one bind word per item (BoP vs Soulbound from bindType),
QM-103 Fill never attaches a soulbound item (refused at four layers), QM-106 the blocked hint stops
composing its own bind word, QM-107 prices a suffixed green by its LINK (Auctionator's `gr:<id>:<suffix>`
key, not the plain id). QM-105 repaired the mutation sweep (QM_SRC/QM_HARNESS, re-aimed anchors).
Tagged export: **5358/0** on 48 suites, sweep **67 scripts, 404 caught, 0 survived, 0 invalid**; install
re-gated with the tag's harness: **5358/0**. Tag `v0.28.1`, pushed.

**0.28.0** — QM-094 AH helper panel (`UI/Auction.lua`, 817 lines: drag to pick up, right-click keeps,
chip cycles, zero `PostItem`/`Click(`), QM-095 the row reason measured and ellipsized (plus the hover
wash moved off `HIGHLIGHT`), QM-096 the floor roster drops you and the bank alt (sink untouched),
QM-099 one projection geometry + a 7-day floor on the axis. Frozen-export gate **5103 / 0** on 48
suites; install re-gated with the **tagged** harness (the live one had been re-pinned by QM-097 and
read one false red). Tag `v0.28.0`, pushed.

**0.27.4** — QM-091: section membership is the row's ACTION. The AH pile files under
`Mail to <bank alt>` on a regular toon while `row.verdict` stays `auction`; the Auction house header
stays for the bank alt. Tree and install both 0.27.4, **4813 checks / 0 FAIL on both**, tag `v0.27.4`.

| Version | Date | What it is |
|---|---|---|
| `v0.27.3-harness` | 2026-12-01 | harness: mutations are a gate, and a stale anchor is a red |
| `v0.27.3` | 2026-12-01 | 0.27.3: the window opens on LOOK, follows the mailbox home, and the projection can show its whole line |
| `v0.27.2` | 2026-12-01 | 0.27.2: the gold page reads right, and the Orders tab ships behind a flag |
| `v0.27.1` | 2026-12-01 | 0.27.1: the badge sits in the header, and the CTA stops shouting |
| `v0.27.0` | 2026-12-01 | 0.27.0: Facteur owns the gold ledger - and mailing yourself no longer looks like a loss |
| `v0.26.7` | 2026-12-01 | 0.26.7: the gold page becomes readable - projection, a ramp toward the ground, a hover that keeps its hue, a mark you can see |
| `v0.26.6` | 2026-12-01 | 0.26.6 — no template text left |
| `v0.26.5` | 2026-12-01 | 0.26.5 — physical-pixel text everywhere |
| `v0.26.4` | 2026-12-01 | 0.26.4 — gold in transit, text on real pixels |
| `v0.26.3` | 2026-12-01 | 0.26.3 — the minimap mark |
| `v0.26.2` | 2026-11-30 | 0.26.2 — the verdict tells the truth |
| `v0.26.1` | 2026-11-30 | 0.26.1: the EUI font key follows the name; historical notes get a banner |
| `v0.26.0` | 2026-11-30 | Facteur 0.26.0 - renamed from Quartermaster (no DB migration) |
| `v0.25.5` | 2026-11-30 | 0.25.5: hover an item and Facteur tells you what it would do |
| `v0.25.4` | 2026-11-30 | 0.25.4: a gold target you can see on the chart |
| `v0.25.3` | 2026-11-30 | 0.25.3: gold is Syndicator's, and QM keeps no ledger of its own |
| `v0.25.2` | 2026-11-30 | 0.25.2: gold bars read bottom-up by purse, six steps you can tell apart, tooltip names the colours |
| `v0.25.1` | 2026-11-30 | 0.25.1: the Fill label fits, and an empty gold bucket says so |
| `v0.25.0` | 2026-11-30 | 0.25.0: QM speaks EllesmereUI, one action on the item tab, gold shows who has what |
| `v0.24.0` | 2026-11-30 | 0.24.0: QM text in EUI's font, quest items never shown |
| `v0.23.0` | 2026-11-30 | 0.23.0: one window with ITEMS / SETTINGS / GOLD tabs |
| `v0.22.0` | 2026-11-30 | 0.22.0: AH goes to the bank alt, one glyph per control, settings is the bank alt only |
| `v0.21.0` | 2026-11-30 | 0.21.0: C_Item item reads, exact floor top-up, professions off, vendor cache + right-click keep, diagnostics buttons, gold graph |
| `v0.20.0` | 2026-11-30 | 0.20.0: everyone-needs-at-least-X floor, short-roster routing, floor UI, skip guard |
| `v0.19.5` | 2026-11-30 | 0.19.5: the review's remaining findings |
| `v0.19.4` | 2026-11-30 | 0.19.4: vendor panel clicks, professions fill, drop backstop, split reservations |
| `v0.19.3` | 2026-11-30 | README: commands, file map, interaction rules, dev gate (runall + 5.1 compile); ignore backups/ |

The 0.26.0 release detail (rename, no migration, 2346 checks / 0 FAIL on tree and install) is in the
`v0.26.0` commit body; earlier ladder notes: `notes/0.21.0-release.md`
(0.21.0 — `C_Item` reads, floor top-up, gold graph, diagnostics) and `notes/QM-020-release.md`
(0.20.0 — per-item floor; in-game acceptance still pending, his paste closes it).

Process note (still standing): the 0.20.0 commit/tag/deploy was performed by a worker session without
authorisation; the release was re-verified by the PM and kept. See the comment on `t_163ca48c`.

## Done — cards closed since the rename (QM-020 … QM-089)

| Card | Result | DB task |
|---|---|---|
| QM-020 | a: per-item floor rule — data model, Judge application, "who is short" query | t_0822c3d6 |
| QM-021 | floor caps overrides and allocates to every short character (bank's 26 campfires went to one toon) | t_76c96dae |
| QM-022 | floor must apply on the bank alt and beat a mail override (26 kits -> keep 20, send 6) | t_f60259cd |
| QM-023 | professions affinity off — materials sell on the AH, no profession mail routes | t_a26fa6f0 |
| QM-024 | vendor panel only opens on the second try — Place() runs before the merchant frame is laid out | t_acbbf945 |
| QM-025 | vendor panel — right-click a row moves it from VEND to KEEP | t_7a5e2f35 |
| QM-026 | account gold history — sampled series + a bar graph window | t_0f0fa978 |
| QM-027 | diagnostics menu must not register in UISpecialFrames (0.19.5 rule) | t_e3ac4b51 |
| QM-028 | two more frames still in UISpecialFrames (Settings, debug dump) — pre-existing | t_7973c135 |
| QM-029 | AH-category items are mailed to the bank alt from any other character | t_59fa5258 |
| QM-030 | every close button draws two X's and every caret draws a third mark — one glyph per control | t_d237cc56 |
| QM-031 | who-is-who keeps only the bank alt (professions gone from settings and login) | t_76ebaebe |
| QM-032 | tabbed window — ITEMS / SETTINGS / GOLD in one frame | t_f9bd8d00 |
| QM-033 | render QM text in EllesmereUI's default font (with the Blizzard fallback) | t_90fad78c |
| QM-034 | quest items are never shown — drop the toggle, keep the flag for /qm debug | t_3c085ba2 |
| QM-035 | subscribe to the EllesmereUI skin contract — accent, panel and font live, no hardcoded palette | t_d2decb10 |
| QM-036 | apply decision B (accent section headers) + prove every button is square | t_a9b06933 |
| QM-037 | ITEMS tab loses Settings + Copy debug, and Fill has to look like the primary action | t_46d5bf5f |
| QM-038 | Settings GOLD section keeps only its two inputs — the gold readout moves to the Gold tab | t_a151db2f |
| QM-039 | gold chart — stacked bars per character, plus a details section at the bottom | t_e6ad059d |
| QM-040 | gold chart — y-axis toggle, start at 0 or at the minimum | t_d7247e12 |
| QM-041 | bug): "No AH price yet" while Auctionator has a price — add Auctionator as the fallback source | t_15fbcc66 |
| QM-042 | bug): the FILL CTA's label is vertically clipped — fit the text to the button, in both faces | t_d142108b |
| QM-043 | bug): a bucket with no sample draws nothing — the gold chart shows a hole between bars | t_aa1ba9bb |
| QM-044 | gold bars — smallest segment on top, a contrast-spaced palette, and a per-bar tooltip naming each colour | t_21b75e1a |
| QM-045 | gold reads Syndicator's per-character money (and warband bank) instead of only QM's last-known ledger | t_5b4a2d4d |
| QM-046 | gold comes from Syndicator only — QM stops tracking amounts itself | t_57fcdc99 |
| QM-047 | rename to Facteur (0.26.0) - no DB migration, no /qm alias, docs renamed | t_37133f91 |
| QM-048 | gold target — a setting in the GOLD section, drawn as a dotted reference line on the chart | t_65d7d7ec |
| QM-049 | item tooltip gets a Facteur section showing that item's decision | t_50cc9728 |
| QM-050 | drop warband entirely — Forever has no warband bank | t_b643fdfb |
| QM-051 | clear the last of the old name — the EUI font key and the live docs | t_c6af9be2 |
| QM-052 | bug): REFRESH must actually re-judge — instrument the pass, prove it in the harness | t_389fb51b |
| QM-053 | bug): "No AH price yet" while a price exists — say the real blocker, and stop gating mats on a vendor... | t_0e7542ad |
| QM-054 | bug): a dagger is "Upgrade for you" for a paladin — gate weapons by the client's usability answer, and... | t_374a7473 |
| QM-055 | upgrades consult Pawn when it has an opinion (nil falls back to ilvl) | t_1feba831 |
| QM-056 | the minimap button wears the Facteur mark (32x32 TGA, one border, no toc line) | t_b7199bff |
| QM-057 | Gold tab gets a TARGET toggle — include the target in the scale, and say when it is off chart | t_e0b87e84 |
| QM-058 | gold bars wear an accent ramp — one hue, five steps, repainted live | t_12ed4ba9 |
| QM-059 | the window header carries the Facteur mark (16x16, accent-tinted, follows EUI) | t_5f200044 |
| QM-060 | bug): gold in transit — a transfer between your own characters is not a loss | t_6d084416 |
| QM-061 | follow-up: the last template-sized text — UI/GoldGraph.lua (18 sites) still renders 6.4 px at uiScale... | t_6ef1d326 |
| QM-062 | the gate must not go red for shipping — unpin the frozen version guard, and prove text at 0.5/0.75 | t_60e9e47f |
| QM-063 | time-to-target projection in the gold graph — least squares on real timestamps, honest about samples | t_2993e6a8 |
| QM-064 | bars you can tell apart, a hover that keeps its hue, and a header logo that is actually visible | t_67b46b2f |
| QM-065 | carry the last known gold across logged-off gaps — ghosts on the chart, measured points only in the fit | t_826802de |
| QM-066 | mailbox gold is not account gold — the total is purses only, the cap sits outside the bar | t_22a09b0c |
| QM-067 | Facteur owns the purse ledger — seed once from Syndicator, then stop depending on it for gold | t_27e88969 |
| QM-068 | deploy.sh must prune files the tree no longer has — after backing them up | t_a030f98f |
| QM-069 | the header mark is drawn BELOW the title band — TOPLEFT anchor fed a CENTER formula | t_c16159c8 |
| QM-070 | the CTA looks bigger because it is OUTLINED and its neighbour is not — one text rule per band | t_4e55921a |
| QM-071 | FILL is the ghost with an accent border — one button shape in the footer | t_e0d0aed4 |
| QM-072 | draw the projection as a dashed accent line (and stop hiding it at 7 px) | t_1f8bf254 |
| QM-073 | bar gaps alternate 1 px / 2 px — the row is laid out in UI units on a fractional scale | t_f1ffd201 |
| QM-074 | gold page gets a graded y-axis — a mark every 10g, round values, pooled textures | t_4b68d6db |
| QM-075 | make the header mark uncoverable — own frame level, OVERLAY, no mouse, and a debug line | t_e3d073a3 |
| QM-076 | the foot is small, dim and clipped — size it from its content and prove it fits | t_b525a70c |
| QM-077 | a hunter's bow reads "Can't use" — prove the API call shape, and name the real gate | t_f940d2c9 |
| QM-078 | vendor list is inset 1 unit left and 19 right — put the padding in the position, not just the width | t_fc1f993a |
| QM-079 | reagents always go to the AH — the sell gates may warn, never reroute | t_be429521 |
| QM-080 | Orders tab v1 — a priced shopping list for the bank alt, manual orders only | t_a6e7cfb4 |
| QM-081 | Orders writes an Auctionator shopping list (names only — counts stay in Facteur) | t_73332c8f |
| QM-082 | recipe orders — a craft count that multiplies every reagent, yield-aware, detach-safe | t_e73b4ef9 |
| QM-083 | repair QM-077's mutation proof — a stale M1 and no mutant for the bare-id bug | t_4e4fdda4 |
| QM-084 | an unappliable mutant is a failure — sweep every script, fail on invalid, name missing anchors | t_16775a7d |
| QM-085 | Logic/Credits.lua throws at load — ns.Credits is nil and the credit suite dies at line 315 | t_7a417464 |
| QM-086 | re-home the version-pair mutants onto a bash gate, and triage the 32 legacy mutation scripts | t_25e497e3 |
| QM-087 | goldfoot still asserts QM-023's dead material policy — seven stale cases after QM-079 | t_75ccc79c |
| QM-088 | sections fold to LOOK-only on open, and the window follows the mailbox however it was opened | t_cbec0504 |
| QM-089 | a PROJ switch that expands the x-axis to the target so the whole projection line is visible | t_586901a3 |

QM-000 … QM-019 shipped across 0.11.0 – 0.19.5 (archived on the DB board; 0.19.4/0.19.5 were the
code-review fixes). Notes for each card live in `notes/QM-*.md`, the reasoning ledgers in
`notes/thinking/QM-*.md`.
