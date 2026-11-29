# QM-014 evidence — gold rides Fill, settings page, no dead buttons

Shipped as **0.15.5** to `_forever_\Interface\AddOns\Quartermaster` (16 files copied,
install == tree byte-for-byte, `diff -r -x '*.bak*'` exit 0).

## 1. Why gold did not ride the Fill button (two defects, both proven)

### (a) The caller passed the module instead of the recipient — the real cause
`Logic/Gold.lua` declares `function Gold.FillMailMoney(to)` **with a dot**, and
`UI/Main.lua` called it colon-style through pcall:

```lua
local okMoney, gotMoney, hint = pcall(ns.Gold.FillMailMoney, ns.Gold, to)
```

That call delivers `ns.Gold` as `to` and the real recipient as an ignored second
argument. `ns.SameToon(table, bank)` is false for a non-string, so the surplus was
**never** put on the mail — with no error, even when the player was 150g over the
keep. Every unit test called `ns.Gold.FillMailMoney("Name")` directly, so the
suite could not see it.

Proved before touching anything: `tools/harness/qm014.lua` case [1] drives
`Main.FillMail()` (the player's button) and asserts what reaches `Mail:Fill`.
On the 0.15.2 tree it printed `FAIL ... :: nil`; after the fix `PASS` with 1500000.

Fix: call it with the recipient only (`pcall(ns.Gold.FillMailMoney, to)`), and the
function now recovers the other shape too (`if type(to) == "table" then to = second end`)
so this class of slip cannot silently drop money again.

### (b) The silent nil the card was written around
`if keep <= 0 or excess <= 0 then return nil end` said nothing when a toon carried
less than the keep (his state: carry < keep 17870). Now:

* no keep set -> silent (the rule is off; no nagging);
* surplus gone -> `no surplus - you carry 12g 34s, the keep is 17g 87s - lower the keep to ride gold`;
* no bank alt -> `surplus 150g on you - set a bank alt in /qms to send it`;
* mail to anyone but the bank alt -> `surplus 150g on you - it rides a Fill mail to Amelia Bankerson, not this one`;
* bank alt itself -> the existing friendly line.

`Main.FillMail` prints the hint even when `money` is nil (it was already outside the
`if money` branch; the comment now says so).

## 2. The gold button and the Rescan button are gone

* `UI/Gold.lua` deleted (moved to `backups/QM-014/Gold-ui.removed.lua`; the installed
  copy is `UI/Gold.lua.bak-0153.removed` so it cannot load), removed from the `.toc`
  and from `tools/harness/run.js`.
* "Mail the extra" deleted from the gold window and from Settings. `Gold.MailExcess`
  survives as the `/qm gold send` path only (chat command, not a button) — it is the
  one way to send gold when there is nothing to mail; nothing else calls it.
* Footer: Rescan deleted, `Fill mail` now starts the row, `Who is who` became
  **Settings** (it opens the merged page), `Copy debug` unchanged. The separate
  **Gold** button is deleted too — gold lives on that page now.
* `Bags are empty — Rescan` -> `Bags are empty`; minimap tooltip says "Right-click: settings".

## 3. One settings page (who-is-who + gold)

`UI/Settings.lua`, 700x600, two columns split by a hairline:

* left — WHO IS WHO: the seven role boxes (six professions + bank alt), the name
  autocomplete unchanged, the toon chips, "You are:".
* right — GOLD: every recorded purse, richest first, **exact** `Gold.BoxMoney`
  (`178g 70s 50c`, not `178g 70s`), a total line, the account keep box, this toon's
  keep box, and the rule in force ("you carry 250g - 150g over the keep (the account
  amount), for Amelia Bankerson"). Refreshed on show, after any keep edit, and on
  `PLAYER_MONEY`.
* `/qms` and `/qm s` open it; **`/gold`** is registered and opens the same page with
  the GOLD header flashing the accent for 2s (fixed layout, nothing scrolls).
* The ledger rows wear the QM-013 alternating band when `ns.Skin` is present
  (guarded call), so the skin pass has nothing to redo here.

## 4. Scan on open

`Main:Toggle`/OnShow already go `Refresh -> Judge:Verdicts -> Scan:All`, so an open is
a genuine rescan; the button only duplicated it. `/qm rescan` forces one and reports
`rescanned: N stack(s) in the bags`.

## Evidence (real output, repo and install are identical)

    check.js          15 ok / 0 failed, upvalues max 34 (UI\Main.lua; target <= 40)
    lua51compile.py   15 ok / 0 FAIL   (real Lua 5.1 via lupa, install dir too)
    autocomplete.lua  112 PASS / 0 FAIL
    debug.lua         101 PASS / 0 FAIL
    mailmoney.lua      63 PASS / 0 FAIL
    ux1.lua           150 PASS / 0 FAIL   (footer order rewritten: Fill mail, Settings, Copy debug)
    ux2.lua           148 PASS / 0 FAIL
    ux3.lua            57 PASS / 0 FAIL   (QM-013's suite, incl. the new ledger-stripe case)
    splitstack.lua     48 PASS / 0 FAIL
    syndicator.lua     38 PASS / 0 FAIL
    qm014.lua          27 PASS / 0 FAIL   (new)
    harness.lua        50 PASS / 0 FAIL

`tools/harness/qm014.lua` is new: 8 groups, 27 checks, all through player-facing paths
(`Main.FillMail`, the real EditBox handlers, `/gold`, `/qm rescan`, the footer buttons).

### Mutation sweep — `tools/harness/mutate-qm014.sh` (5/5 CAUGHT)

    caller: the 0.15.2 colon-style pcall + no recovery  -> FAIL qm014 [1] (money nil)
    silent: `if excess <= 0 then return nil end`        -> FAIL qm014 [2] (no line)
    button: a real "Rescan" button added to the footer  -> FAIL qm014 [6]
    slash:  /gold registered as /qmg                     -> FAIL qm014 [8]
    ledger: `ns.Prices.Money` instead of BoxMoney        -> FAIL qm014 [5] (178g 70s)

The first run of `button` MISSED: the mutant repainted `mailButton`'s label, which
`PaintMailButton` overwrites on every draw — the mutant, not the test, was wrong; the
mutation now injects a real button, and a control check ("the footer is readable")
keeps the two "no ..." assertions from passing on an empty walk.

## In-game acceptance (his to run, nothing else owed)

1. `/reload`. Fill mail at the mailbox with keep < carried -> the Send Money field
   holds the difference, Send Money is ticked, one line, nothing sent.
2. Fill mail with keep > carried -> one chat line: `no surplus - you carry X, the keep is Y ...`.
3. `/gold` -> the settings page, GOLD header lit; edit both boxes (Enter saves, Esc cancels).
4. Footer: Fill mail, Settings, Copy debug. No Rescan, no Gold, no Mail the extra.
5. Bag window opens -> list is fresh without pressing anything; `/qm rescan` still answers.

## Notes / caveats

* Version ladder: the tree was already at 0.15.3 (QM-013's bump). QM-014 shipped
  0.15.3 (first copy), then 0.15.4 and 0.15.5 as the layout settled; nothing was demoted.
* QM-013's worker was still writing into this tree when the card was worked (skin hooks
  in `Main.lua`, `UI/Skin.lua`, `tools/harness/ux3.lua`). Every one of its hunks is kept,
  `UI\Skin.lua` is in the toc, and its suite is green on the shipped tree. The one thing
  it must fix when it resumes: nothing in `ux3.lua` — but its card should note the gold
  widgets were renamed (`QuartermasterGoldKeep` -> `QuartermasterKeepGold`,
  `QuartermasterGoldToonKeep` -> `QuartermasterKeepToon`).
* The settings window is 700x600, centred; at a very low resolution or a large UI
  scale it may sit tight. Only the client can settle that.
* Backups: `backups/QM-014/` (Gold logic + UI, Settings, Main, toc, run.js,
  autocomplete) plus dated `.bak-0155` files in the install. `backups/QM-014/Main.lua`
  is the pre-QM-014 file and already contains QM-013's skin hooks — never restore it
  whole over a newer tree.
