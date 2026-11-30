# Facteur

An addon for **WoW Forever** (client 1.60.x, interface 16001) that tells you what to do with
every item in your bags: **keep it**, **mail it to the toon who needs it**, **vendor it**, or
**auction it** — with real CraftersJournal prices behind the verdicts.

```
## Author: pyrho        ## SavedVariables: FacteurDB
## OptionalDeps: EllesmereUI, Syndicator
```

> **0.26.0 — renamed from Quartermaster.** The addon is `Facteur` from this version on: folder,
> `Facteur.toc`, the save `FacteurDB`, and the slash commands `/fac` / `/facteur` (`/fs` for
> settings, `/gold` unchanged). The old `/qm` command is gone on purpose — no alias. The saved
> state starts fresh: `WTF\...\SavedVariables\Quartermaster.lua` is left on disk untouched and
> never read.

## Install

Copy the `src/Facteur` folder into
`Battle.net\World of Warcraft\_forever_\Interface\AddOns\Facteur`.
The addon folder must be named exactly `Facteur`. Reload (`/reload`) after updating.

## Commands

| Command | What it does |
|---|---|
| `/fac` | Open the main window (it also opens itself at the mailbox) |
| `/fs` | Open the settings page (gold rules, who-is-who, per-toon keep) |
| `/fac debug` | One pasteable state dump of the whole addon |
| `/fac debug mail` | Same, focused on the mail/money path |
| `/fac test` | Self-test: runs every pipeline stage against the live game, PASS/FAIL per stage |
| `/fac rescan` | Force a bag rescan (normally the window-open scan is enough) |
| `/fac clear` | Clear all manual overrides |
| `/fac who <name>` | Set a toon's role (leatherworker, tailor, …) |
| `/fac gold` | Gold ledger line for this session |

## The pieces

| Folder | Purpose |
|---|---|
| `Core/Core.lua` | boot, `ns`, version (`Facteur.toc` must match), save `FacteurDB` |
| `Data/Professions.lua`, `Data/Prices.lua` | role knowledge; the 2x vendor-vs-AH rule and CJ parsing |
| `Logic/Scan.lua`, `Logic/Judge.lua` | bag scan (per-stack entries) and the verdict engine (keep/mail/vendor/auction/look) |
| `Logic/Syndicator.lua` | read-only bridge to Syndicator (`Syndicator.API.*` only): cross-toon stock hints |
| `Logic/Disenchant.lua` | reads Disenchant Buddy's tooltip output (hidden tooltip probe) to price DE routes |
| `Logic/Alts.lua` | the bank alt (surplus gold rides to this toon) |
| `Logic/Gold.lua` | keep-per-toon rules, `MailExcess`, the `MoneyInputFrame_SetCopper` writer |
| `Logic/Mail.lua` | fills the Send Mail page: items + money on one letter; **it never presses Send** |
| `Logic/Debug.lua` | the `/fac debug` dump sections |
| `UI/Skin.lua` | the Hairline-style skin (drawn from `WHITE8X8`, no gradients) |
| `UI/Eui.lua` | optional EllesmereUI shell hookup only — all chrome lives in `UI/Skin.lua` |
| `UI/Main.lua` | the grouped window, chips, drag & drop, selection, mailbox auto-open |
| `UI/Vendor.lua` | the vendor side panel (own event frame, zero Main.lua coupling) |
| `UI/Settings.lua`, `UI/Minimap.lua` | settings page, floating button |

## Interaction rules (by design, not by accident)

- **Clicks do the writes.** Selling (`C_Container.UseContainerItem` at a vendor) and mail
  sending happen only from your click. Nothing sells, mails or moves a stack on a timer.
- **Gold rides Fill mail to the bank alt only** — one letter carries items + surplus, you press
  Send once. With no items the letter is gold-only.
- **A gold-only mail is a real outcome.** Fill mail with an empty item pile still ships the surplus.
- **Verdict surfaces are display-only**: chips cycle, right-click menus, drag an item from your
  bags onto a section header to classify it — all of it writes the same override pipeline.
- **Never writes another addon's data.** CraftersJournal (prices) and Syndicator (stock) are
  read-only sources; Disenchant Buddy is read through a hidden tooltip, never its save.

## Developing

```
bash tools/harness/runall.sh        # the whole gate: parse as Lua 5.1, real 5.1 compile
                                    # (upvalue/local caps), and every behaviour suite
node tools/mcp-lint.js              # Forever API lint (needs the hated-wow-mcp notes)
```

- The client is **Lua 5.1**: 60 upvalues / 200 locals per function, no `SetGradientAlpha`,
  no `SellItem` global, no `GetCursorItem` (use `GetCursorInfo`), merchant events are
  `MERCHANT_SHOW`/`MERCHANT_CLOSED` (there is no `VENDOR_SHOW`).
- `check.js` counts upvalues per function and FAILs above 60 (target 40) — a fully green
  suite once shipped an uncompilable UI file that killed `/fac` at load; the counter exists
  so that never repeats.
- Cards, decisions and evidence live in `kanban/cards/` and `notes/`. `backups/` carries the
  per-deploy `.bak` tree (git-ignored).
- Version lives in **two** places that must move together: `Facteur.toc` (`## Version:`)
  and `Core/Core.lua` (`ns.version`).
