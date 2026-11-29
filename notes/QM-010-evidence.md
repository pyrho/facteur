# QM-010 evidence — mailbox-aware QM (auto-open + surplus gold on Fill mail)

Date: 2026-11-29. Tree version 0.15.1 (sibling card took 0.15.0 for Syndicator).
Deployed to the game install as 0.15.1 (partial deploy: this card's files only — see §5).

## 1. The event names, verified (not memory)

`wow_api_event_search` flavor **forever**, query "MAIL":

```
MAIL_SHOW    system: MailInfo   payload: (none documented)
MAIL_CLOSED  system: MailInfo   payload: (none documented)
```

Both exist on 16001 and carry no payload, so the handler only ever reads the event
name. (Also present: MAIL_INBOX_UPDATE, MAIL_SEND_SUCCESS, SEND_MAIL_MONEY_CHANGED.)

## 2. What changed

| file | change |
|---|---|
| `Logic/Mail.lua` | `Mail:FillMoney` split: the money writer is now `Mail:MoneyOnMail(copper, rec)` (radio → input frame → read-back, nothing sent, `Mail.lastMoney` record). `Mail:Fill(delivery)` accepts `delivery.money` and puts it on the SAME mail after the items, once per fill (`attempt.money` / `attempt.moneyWhy` for /qm debug). |
| `Logic/Gold.lua` | `Gold.IsBank()`, `Gold.BankLine()` ("you are the bank - the stash stays here (<carried>)"), `Gold.FillMailMoney(to)` → the copper that should ride a Fill mail + at most one chat line. `MailExcess` refuses on the bank alt before computing an excess. |
| `UI/Main.lua` | `mailAutoOpened` flag; `MAIL_SHOW` opens the window unless in combat or the player already had it open; `MAIL_CLOSED` closes only what the mailbox opened (frame's OnHide also clears the flag, so re-opening by hand stays the player's). `Main.FillMail` passes `Gold.FillMailMoney(to)` into `Mail:Fill`. `Main.MailboxAutoOpened()` for diagnostics. |
| `Logic/Debug.lua` | zone line gains `mailAutoOpen=`; the mail block gains `gold on mail : <n> copper rides this mail` when a fill carried money. |
| `Quartermaster.toc`, `Core/Core.lua` | 0.15.1. |

Rules kept: nothing is ever sent (the player presses Send), the money path is guarded by
the mailbox being open and by InCombatLockdown, and no diagnostic rescans (Judge.last /
Scan.last only).

## 3. Evidence — the card's own commands

From the canonical harness (`cache/scratch/luacheck`, synced byte-identical from
`tools/harness`):

```
node check.js <repo>/src/Quartermaster
  -> 15 ok, 0 failed; highest upvalue count 34 (UI\Main.lua, limit 60)

node run.js <repo>/src/Quartermaster harness.lua autocomplete.lua
  -> PASS=111 FAIL=0   (was 87; +24 QM-010 checks)
```

Full gate, `bash tools/harness/runall.sh` (tree):

```
check.js 15 ok / 0 failed; real Lua 5.1 compile ok=15 FAIL=0
autocomplete 111/0  debug 101/0  mailmoney 63/0  ux1 149/0  ux2 148/0  splitstack 48/0  harness 50/0
syndicator 25/11  <- another card's live, unfinished suite (see §5)
```

mailmoney went 58 -> 63 (+5 for `Mail:MoneyOnMail` directly).

## 4. New checks, and proof each one bites

autocomplete.lua (fired through the frames the addon registered for MAIL_SHOW /
MAIL_CLOSED; the strict stub has no event registry, so CreateFrame is wrapped for the
load and each frame's OnEvent is called with the event name — the ux2.lua pattern):

- MAIL_SHOW stub fires -> window shown, and `Main.MailboxAutoOpened()` true
- MAIL_CLOSED -> window hidden, flag false
- player opened it first (Toggle before MAIL_SHOW) -> MAIL_CLOSED leaves it
- InCombatLockdown true -> MAIL_SHOW does not open it
- `Gold.FillMailMoney(bank)` -> 1500000 copper (250g carried, 100g kept), no hint
- `Gold.FillMailMoney(other)` -> nil + the one line `surplus 150g on you - "Mail the extra" in /gold sends it to Amelia Bankerson`
- current toon IS the bank -> `MailExcess` refused with "you are the bank - the stash stays here (250g)"; the fill flow answers the same
- Fill with `money=1500000`: 1 item attached, Send Money radio ticked, input frame holds
  1500000, read-back 1500000, recipient = bank alt, `lastFill.money == 1500000`, nothing sent
- Fill to another toon: item attached, no money set, input frame 0, `lastFill.money == nil`
- `Main.FillMail()` to another toon prints exactly ONE "Mail the extra" line

Negative controls (mutants on a scratch copy of `src`, `backups/QM-010/mut010b.sh`, `mut010c.sh`):

```
CAUGHT 1  drop frame:Show() from MAIL_SHOW          -> "opening a mailbox opens the /qm window"
CAUGHT 2  delivery.money forced to 0                 -> radio ticked / frame holds the excess
CAUGHT 3  the "Mail the extra" hint made unreachable -> both hint checks
CAUGHT 4  no bank-alt guard in MailExcess            -> friendly-line check
CAUGHT 5  FillMail drops the FillMailMoney call      -> one-hint check
CAUGHT 6  MAIL_CLOSED no longer hides               -> close + flag checks
CAUGHT 7  no bank-alt guard in FillMailMoney         -> fill-flow friendly line
```
No mutant survived. Also: the new checks against the pre-change files (backups) go red —
autocomplete fails at "opening a mailbox opens the /qm window" and then dies on the
missing `Main.MailboxAutoOpened`, i.e. they are not vacuous.

## 5. Deploy (why this one is a partial deploy)

Another card (Syndicator / QM-012) was live in the same working tree: it had already
bumped the toc/Core to 0.15.0 and added `Logic\Syndicator.lua` to the toc while its own
suite was red (25 PASS / 11 FAIL). A full-tree deploy would have shipped that in-progress
file into his client, and a toc naming a file that is not installed stops the whole addon
from loading.

So the deploy copied only this card's files, each backed up first:

```
Logic/Mail.lua.bak-0151  Logic/Gold.lua.bak-0151  Logic/Debug.lua.bak-0151
UI/Main.lua.bak-0151     Core/Core.lua.bak-0151   Quartermaster.toc.bak-0151
```

and wrote the installed toc as the tree toc **minus** `Logic\Syndicator.lua`
(and minus `, Syndicator` in OptionalDeps), `## Version: 0.15.1`.

Proof the shipped bytes are good (`backups/QM-010/verify010c.sh`, run against the INSTALL
directory, with a run.js that does not list the not-installed Syndicator.lua):

```
## Version: 0.15.1
real Lua 5.1 (lupa) compile: ok=14 FAIL=0
check.js on the install:    14 ok, 0 failed (max upvalues 34)
autocomplete 111/0  debug 101/0  mailmoney 63/0  ux1 149/0  ux2 148/0  splitstack 48/0  harness 50/0
```

tree-vs-install diff after the deploy: only the sibling's `Logic/Judge.lua`,
`Logic/Syndicator.lua` and the toc's Syndicator line — nothing of this card's.

## 6. In-game acceptance (user-run, still owed)

1. On a non-bank toon: open a mailbox -> the /qm window opens by itself.
2. Close the mailbox -> it closes again. (Open /qm by hand first, then a mailbox: it
   stays open when the mailbox closes.)
3. With a surplus over the keep and the bank alt set: press "Fill mail: <bank> (N)" ->
   items attach AND the money input shows the excess, Send Money ticked, without
   pressing anything else. Check the page, press Send ONCE.
4. Press "Fill mail: <a profession toon>" with a surplus -> no money on that mail, one
   chat line: `surplus <money> on you - "Mail the extra" in /gold sends it to <bank>`.
5. On the bank alt: /gold -> "Mail the extra" answers `you are the bank - the stash stays
   here (<total>)`.
6. Paste `/qm debug mail` (the block now carries `gold on mail : ...` and the zone line
   carries `mailAutoOpen=true/false`).
