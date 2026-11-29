# QM-006 evidence: `/qm debug` (one pasteable state dump + Copy debug button)

Worker: mcnabb (kanban t_13b460d2). Written 2026-11-29. Nothing here was run in the game client:
every "PASS" below is the fengari/Lua-5.3 harness against a strict WoW API stub. The acceptance
test is still the user's paste from a mailbox (see the last section).

## What changed (src/Quartermaster)

| File | Change |
|---|---|
| `Logic/Debug.lua` (new, `ns.Debug`) | `Build([arg])` returns the dump; `Run([arg])` = chat (one `|cff33ff99QM|r ` line per section) + the read-only copy window; `Show(text)`; `Slash(rest)`. |
| `Core/Core.lua` | `ns.Call` now records what it swallows: counters + a ring of the last 10 distinct failures (path, message, caller line) + a separate tally of APIs that do not exist on this client. Also `ns.PCall` (call + "did it throw"), `ns.Silent` (run a function without counting its ns.Call misses), `ns.Now`, `ns.SKILLLINE_ROLE`; `ns.version` was stale at `0.1.0`. `ns.Call` returns are now passed straight through `pcall` (a `nil` in the middle of `GetItemInfo`'s returns keeps its position). |
| `Logic/Scan.lua` | `Scan:All` leaves `Scan.last = {at, bags, total, used}`; each slot entry carries `infoCached` (false = `GetItemInfo` answered nil, i.e. cold item cache). |
| `Logic/Judge.lua` | `Judge:Verdicts` leaves `Judge.last = {rows, at, layout}` (what the dump reads instead of scanning); `Judge:FirstDeliveryFrom(rows)` split out of `FirstDelivery`. |
| `Logic/Mail.lua` | `Mail:CanFill(to)` (the old pre-flight checks of `Fill`, same order and wording, read-only), `Mail:Attached()` (`HasSendMailItem(1..12)`), `Mail.lastFill` (every slot tried, pickup, `ClickSendMailItemButton` outcome, cursor after, result) and `Mail.lastMoney` (copper, method, refusal). **No behaviour change**: the money path is still setter-first (that is QM-007). |
| `Data/Prices.lua` | `Prices.Status()`: source / parsed? / entries / scan age **without parsing** the megabyte scan. |
| `UI/Settings.lua` | The old `Debug` button (it sat exactly on top of "Use this toon's skills") is now **Copy debug**, bottom-right, one row up. |
| `UI/Main.lua` | `/qm debug [mail|settings|open]` goes to `ns.Debug.Slash`. The old autocomplete report lives on as `/qm debug settings` and `/qm debug open` (QM-003 still works). |
| `Quartermaster.toc` | `Logic\Debug.lua` after `Logic\Mail.lua`; `## Version: 0.12.0`. |

Pre-change copies of every file I touched: `backups/QM-006/` (git-ignored through `.git/info/exclude`).

## Rules from the card, and how each is enforced

* **Never throws.** Every section is its own `pcall`; game calls go through `Try()`; table reads are
  nil-guarded. Harness check [2] makes `GetBuildInfo`, `UnitName`, `GetProfessions`... all throw, fills
  `ns.db` with garbage, sets `ns.db = nil`, `UISpecialFrames = "oops"`, and still gets every header.
* **Read-only.** The dump never scans: bag state comes from `Judge.last` (the window's Rescan result),
  printed with its `age=`; before any scan it says `no scan yet: open /qm or press Rescan`. Check [3]
  counts every bag/link/item-info/pickup call during `Build` (all zero), compares `ns.db` byte for byte
  before/after, and checks the price scan is still unparsed afterwards. Its own game calls bypass
  `ns.Call`, and module calls go through `ns.Silent`, so reading the dump does not move the error counts
  it prints (check [4]; this started to matter when QM-002 put `ns.Call`s inside `Prices.Track`).
* **No new dependency.** Prices only through `Data/Prices.lua`.

## Commands and results (all from `cache/scratch/luacheck`, node 26.12.1)

    node check.js    <repo>/src/Quartermaster                     -> 14 ok, 0 failed      (13 + Debug.lua)
    node run.js      <repo>/src/Quartermaster harness.lua         -> 48 PASS, 0 FAIL
    node run.js      <repo>/src/Quartermaster harness.lua autocomplete.lua   -> 51 PASS, 0 FAIL (scratch copy)
    (same, repo tools/harness copy with QM-001's gold checks)     -> 68 PASS, 0 FAIL
    node run.js      <repo>/src/Quartermaster harness.lua debug.lua          -> 101 PASS, 0 FAIL
    node tools/mcp-lint.js   (hated-wow-mcp, flavor forever)      -> 0 errors, 0 warnings, 19 notes (all global-frame-name)

`debug.lua` replaces `RUN` (like `autocomplete.lua`), so it runs on its own after `harness.lua`. Copies
of the whole harness are in `tools/harness/` (identical to scratch; `NODE_PATH` must be a `C:/...` path,
not `/c/...`). `run.js` got `Logic/Debug.lua` in its file list, `harness.lua` got `SetMultiLine` and
`SetFontObject` in its strict method list (both exist on 16001, see provenance).

The card's four checks:

1. **Nothing configured** (no roles, no bags, no mailbox, cold prices): `[1]` 13 checks. Every header, in
   order, between `=== Quartermaster <ver> debug ===` and `=== end ===`; no `nil` anywhere in the text.
2. **Fake bag, 3 items** (`[3]`): `keep 1x 1234 Quest MacGuffin -> - [Quest item]`,
   `mail 1x 2770 Copper Ore -> Brigid [Brigid (Blacksmithing)]`, `look 1x 99999 Mystery Thing -> - [Leave it]`,
   `scan : bags=1 slots=3/3 items=3 unclassified=1 unknownItemInfo=1  age=34s`.
3. **`ns.Call` failure recorded** (`[4]`): `errors : 1 handled by ns.Call since login` + `last: <function>: kaboom`;
   a repeat is `x2`; 12 more failures keep the ring at 10 while the counter reads 15; missing APIs are a
   separate `missing-api calls=N` + `missing: name(Nx)` list.
4. **Mail block, mailbox closed** (`[5]`): `canFill=false reason=open a mailbox first attachments=0/12 to=Brigid`,
   the appended block says `attempt : none yet this session`, and after a refused `Fill` it says
   `result : refused: open a mailbox first`.

Beyond the card: `[6]` drives the real `Mail:Fill` against a mail-page stub (two ore stacks, locked-slot
logic, cursor model) and checks the block line by line, including a `ClickSendMailItemButton` that throws
(`THREW: ...`, counted in `errors:`, driver unlocked) and one that leaves the cursor full; the money path
(`method=setter`, then `inputframe` with the boxes read back as `boxes=1g 2s 3c`, then a refusal in combat).
`[7]` clicks the real `/qms` Copy debug button, checks the window/box/ESC/read-only snap-back, the Copy
button (`CopyToClipboard` present / refusing / absent) and `/qm debug`, `debug mail`, `debug open`,
`debug settings`, `debug wat`.

**Mutation check** (so green is not vacuous): seven one-line breakages in a scratch copy (dump rescans;
ring never records; sections unguarded; two sections swapped; button renamed; `CanFill` ignores the
mailbox; `unknownItemInfo` stuck at 0) plus "dump counts its own price lookups" each turn the suite red.

## Sample output (stub world, NOT the client: it is what the harness prints)

    === Quartermaster 0.12.1 debug ===
    client     : 1.60.1 (build 16001, Nov 20 2026)  interface 16001
    player     : Nocturne first=Nocturne realm=Forever
    zone       : Ironforge  inCombat=false  mailboxOpen=false
    roles      : blacksmith=Brigid leatherworker=- tailor=- cook=-
                 alchemist=- enchanter=- bank=Coppergate  (professions=165,185)
    keep       : 1 per character   gold-keep=1000000 (account; 100g 0s)
    scan       : bags=1 slots=3/3 items=3 unclassified=1 unknownItemInfo=1  age=0s
    verdicts   : (first 40, one line each)  judged=3
                 keep 1x 1234 Quest MacGuffin -> - [Quest item]
                 mail 1x 2770 Copper Ore -> Brigid [Brigid (Blacksmithing)]
                 look 1x 99999 Mystery Thing -> - [Leave it]
    prices     : source=CraftersJournal entries=1 cache=?
    mail       : canFill=false reason=open a mailbox first attachments=0/12 to=Brigid box=-
    money      : prepared=0 method=none
                 live: GetSendMailMoney()=? boxes=-  last: no money mail prepared yet
    frames     : main=unbuilt settings=unbuilt minimap=no esc=0
    overrides  : 1 (first 10: 765 -> keep [-])
    errors     : 1 handled by ns.Call since login   missing-api calls=...
                 last: <function>: kaboom
    === end ===

Deviations from the card's template, all additive: `scan` ends with `age=`; `verdicts` header adds
`judged=N`; `mail` adds `box=` (what is typed in the recipient box); `money` adds a `live:` line
(`GetSendMailMoney()` and the three money boxes, which is exactly what QM-007 needs to see);
`keep` shows the toon-or-account source when QM-001's per-character keep is in the tree;
`errors` adds `missing-api calls=` and a `missing:` list; `frames` says `unbuilt` for a window never
opened; the `prices` cold case reads `cache=cold (scan 1.5d old, not parsed yet)`.
"`keep : <n> per character`" is printed as written in the card; `<n>` is the number of per-item
keep-N caps (`ns.db.keepCounts`, account-saved).

## API provenance (hated-wow-mcp 0.8.x, flavor `forever`, interface 16001; API index = community mirror, UI source = Gethe/wow-ui-source@forever 1.60.1)

* `GetAddOnMetadata` is **not** available on Forever; only `C_AddOns.GetAddOnMetadata` is (`wow_api_diff`). The dump uses the namespaced one.
* `CopyToClipboard(text, removeMarkup)` exists; Blizzard's API doc marks it `HasRestrictions = true`; every Blizzard
  call site is inside an `OnClick`. The Copy button calls it from its click and falls back to the selected
  text + Ctrl+C. Outcome in game: **unverified**.
* `HasSendMailItem(i)` and `GetSendMailMoney()`: used as-is by `MailFrame.lua:1294` / `MoneyFrame.lua:127`.
* `debugstack` exists (undocumented signature; Blizzard calls `debugstack()` / `debugstack(level)`). The caller line in `last:`
  trims the first non-`Core.lua` line and never parses it. Real format: **unverified** (harness uses a made-up stack).
* `EditBox:SetMultiLine`, `SetFontObject`, `SetMaxLetters` documented (SimpleEditBoxAPI).
* Lint caught one real thing: a parameter named `max` (and a local `max`) shadow Blizzard's `max`; renamed.

## Unverified until the paste

* That `CopyToClipboard` is accepted from a button click on this client (Ctrl+C on the pre-selected text is the fallback).
* Multi-line `EditBox` auto-height inside `UIPanelScrollFrameTemplate` (I set the height from a generous line estimate).
* The `@ file:line` caller text in `errors:` (depends on `debugstack`'s real format).
* `Frame:IsShown()` on `MailFrame` as "mailbox open" is the same test `Mail:Fill` already used.

## Acceptance (user, in game, at a mailbox)

1. `/qm` -> press **Rescan** (the dump never scans; without this it says `no scan yet`).
2. At the mailbox: press **Fill mail** once (so the last-Fill block has something to show), do NOT press Send.
3. `/qms` -> **Copy debug** (or `/qm debug mail`). The window opens with the text selected; press **Copy** (or Ctrl+C) and paste into the card.

## Collisions in the shared tree

While this ran, two other workers edited the same working tree: QM-001 (`Logic/Gold.lua`, `UI/Gold.lua`, the
`/qm gold` block of `UI/Main.lua`, version `0.12.0` -> `0.12.1` in `Core.lua` + `.toc`, `tools/harness/`
autocomplete) and QM-002 (`Data/Prices.lua`, `Logic/Judge.lua`, `tools/qm002/`). At one point its half-edited
`Main.lua` did not parse. The tree therefore ships **0.12.1**; QM-006 set 0.12.0. Nothing is committed: a
path-limited commit would have split their hunks inside `Core.lua`, `Main.lua`, `Prices.lua`, `Judge.lua`.
