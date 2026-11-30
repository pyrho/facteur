> At the time of this release the addon was called Quartermaster; from 0.26.0 it is Facteur.
>
> **Status: executed.** QM-047 shipped the full rename as 0.26.0 — the addon is `Facteur`, the save is
> `FacteurDB`, and there is no `/qm` alias (§5). The measurements below are the pre-rename ones.

# Renaming Quartermaster — what it actually costs

Read-only investigation on this install, 0.25.2. Question: "Quartermaster" is a well-known addon name;
what does it cost to pick a unique one?

## Short answer

The *code* is cheap. The **SavedVariables key is the only real risk**, and it is 4.7 KB. There are no
bindings or macros pointing at QM, so a rename breaks nothing you have set up by hand. Two depths are
available, and the cheap one has zero data risk.

## 1. What carries the name (measured, not guessed)

| Surface | Count | Notes |
|---|---|---|
| `src/` files containing "Quartermaster" | **16** | mostly the folder path, `ns.` prefix, frame names |
| Named frames (`QuartermasterFrame`, `QuartermasterSettings`, …) | **27** | internal; visible only in Lua error traces |
| `tools/harness` files referencing the folder path | **89** | suite loaders hardcode `src/Quartermaster/...` |
| `notes/` mentions | 37 | documentation, cheap |
| Kanban cards mentioning it | 21 | documentation, cheap |
| **SavedVariables global** | **1** | `QuartermasterDB`, 4.7 KB / 288 lines |
| Slash command strings | 4 | `/qm`, `/quartermaster`, `/qms`, `/gold` |
| Keybinds referencing QM frames | **0** | `bindings-cache.wtf` has no hit |
| Macros referencing `/qm` | **0** | `macros-cache.txt` has no hit |
| Other installed addons depending on this one | **0** | the "Quartermaster" hits in Attune / CraftersJournal / Dicebound are NPC/item text |

The SavedVariables file (`WTF/Account/112735769#1/SavedVariables/Quartermaster.lua`) holds a single
global with `goldHistory` (samples `{t, total, chars}`), plus the authored rules (floors, overrides,
roles, keep counts). **This is the thing not to lose.**

## 2. Why the DB key is the risky part

WoW loads `SavedVariables` from a file named after the **addon folder**, containing the globals named in
the toc's `## SavedVariables:` line. So:

- rename the folder and the file no longer loads at all — the old global never exists, and a runtime
  migration cannot see it;
- keep the folder but change the global name, and the old file loads but the new global is empty.

Three ways out, in ascending cost:

**A. Title-only rename (recommended first step).** `## Title:` changes what the addon list and tooltips
show; folder and `QuartermasterDB` stay. Two-line change, **zero data risk**, reversible. The old name
remains visible only in the folder path and the SV filename.

**B. Full rename with a file migration.** Rename folder + toc + global, and migrate the SV file once:
rewrite `QuartermasterDB = {` to `NewNameDB = {` and move the file to `NewName.lua`. 4.7 KB of Lua, done
by a script, with the original kept as `.bak`. Risk is a bad edit, not volume — and the current install
holds 21 `.bak-*` copies plus the git history.

**C. Full rename with a compatibility shim.** Ship a tiny second addon (`NewName_Import`) that declares
the old global, copies it on first load, then is deleted. Correct for distributing to strangers; overkill
for one install.

## 3. What stays as an alias regardless of depth

- **Slash strings**: this memo recommended keeping `/qm` as an alias — **the player overruled it (§5): no
  `/qm` alias.** The global `SLASH_QUARTERMASTER*` names are internal and were renamed outright.
- **EUI skin name** (`EllesmereUI.RegisterSkin("Quartermaster", …)`) is **user-visible in EUI's skin
  list** — it should change with the addon name.
- **Auctionator callerID** (`Prices.lua:53`, `"Quartermaster"`) is cosmetic (their `InternalVerifyID`
  only rejects an empty string); it can stay or change, no functional difference.

## 4. Where the name is duplicated outside the repo

- install path `Interface/AddOns/Quartermaster` (and its backups);
- git repo dir `C:\Users\black\wow-addons\quartermaster`;
- kanban board slug `quartermaster` (the cockpit script hardcodes it — one line);
- the worker skill's paths (`references/*.md`, the repo path in every card);
- EUI's skin list, after a rename.

A full rename is a **0.26.0**, not a patch: the folder path changes, so the install becomes a new folder
and the old one has to go (kept as a `.bak` folder). Plan for two cards: (1) mechanical rename with the
suite paths, (2) the SavedVariables migration + verification that floors, overrides, roles and the gold
history survived.

## 5. Name: **Facteur** (decided, availability confirmed)

French for the postman *and* the commercial factor — one word for both of QM's jobs (mailing stock to the
bank alt, keeping the books on what the account owns). Slash: `/fac` and `/facteur` only — **no `/qm` alias**, no `/quartermaster`
alias (player's call, 30 Nov: the old name disappears completely). Settings becomes `/fs`, gold keeps
`/gold`. Documentation files whose filenames carry the old name are renamed in the same pass; kanban card
ids (`QM-0NN`) stay as the board's historical record.

Availability: the player checked CurseForge — no addon called `Facteur`; nothing resembling it exists
among the 151 addons installed locally. A cross-site sweep (Wago, WoWInterface, GitHub, French community
sites) **confirmed it independently**: the canonical CurseForge URL 404s, Wago and WoWInterface return no
match, GitHub has no `facteur wow` repo, and the French sites only turn up the unrelated *Factoruide*.
Caveats worth remembering: 7 letters is long for a slash (hence `/fac`), and the name only lands for French
speakers — irrelevant for private use, weaker if this is ever published in English.

The sweep also caught a near-miss worth recording: **Purser** — the first candidate considered — is taken
by *Purser - Gold & Farming Tracker* (Dubforged, CurseForge, **Forever flavour**, Auction & Economy + Bags
& Inventory), created one day before this search. A same-concept addon under the same name. Also taken:
`Provisioner` (204 downloads), `Hoard`, `Tally`, and `Haul` (a live competitor in exactly this niche).
The player's instinct to reject Purser was correct.

Rejected candidates, for the record: Purser (taken, and rejected anyway), Bursar (free), Chandler (free,
wrong trade), Provisioner (taken), Commissary (free, too long).

Criteria: one word, says "who holds the stores", short slash command, no clash with an existing addon,
no clash with a Blizzard UI element.

| Name | Slash | Why |
|---|---|---|
| **Purser** | `/pur` | the officer who keeps the stores *and* the money — exactly QM's two jobs |
| **Bursar** | `/burs` | money-keeper; leans gold |
| **Chandler** | `/chan` | supplier of stores; slightly nautical |
| **Provisioner** | `/prov` | descriptive; Blizzard uses "Provisioner" as a vendor title |
| **Commissary** | `/comm` | the store; longer to type |

Availability still to verify against CurseForge, Wago, WoWInterface and the WoW addon search — pending.

## 6. Decision (player, 30 Nov): drop the DB and start fresh

The player has accepted losing the saved state, which removes the **only** hard part. No migration, no
compatibility shim, no `.bak` dance: the new addon simply starts with an empty database.

What that resets, exactly — these are the keys in `QuartermasterDB` today:

| Key | What it is | Re-entry cost |
|---|---|---|
| `roles` | the bank alt (`Amelia Bankerson`) | one box |
| `minPerToon` | the floor rules (e.g. campfire kits ≥ 20) | one menu entry per floored item |
| `overrides` | per-item verdicts you set by hand | only the ones you care about |
| `keepCounts` | "keep N on this toon" | a few rows |
| `goldKeep` | the two keep inputs | two boxes |
| `known` | learned character names (autocomplete) | rebuilds itself |
| `goldHistory` + `goldGraph.axis` | ~2 days of chart samples, the MIN/0 choice | history restarts; axis re-pick |
| `blacksmithing` … `tailoring` | legacy profession keys from before 0.22.0 | dead, ignore |

**Revised cost: one card, mechanical.** Rename folder + toc + `## Title` + `## SavedVariables` + the
`ns.` prefix, sweep the 89 harness path references and the 27 frame names, re-point the install, the repo
directory, the board slug and the skill paths. No data risk at all, so the rename can be a single 0.26.0
rather than the two cards this note originally proposed.

Sequencing matters more than effort: this touches every file, so it must run **alone**, after QM-046
(gold) lands and while no other worker holds the tree.

## 7. Recommendation

Do the **full rename** as one 0.26.0 card once the name is chosen — dropping the database removed the only
risk, so there is no reason to stage it. The player declined any `/qm` alias (§5), and the install, the repo
dir, the board slug and the skill paths were re-pointed in the same pass.

What is left is volume, not danger: 105 files carrying the name, 27 frame names, and 89 harness path
references. That is exactly the kind of work that goes wrong when two workers touch it at once, so it runs
alone on a quiet tree.
