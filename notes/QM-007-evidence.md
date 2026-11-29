# QM-007 — mail money path: evidence

Status: harness green; **in-game paste still owed by the user** (that closes the card).

## What was wrong (client-extracted, Forever flavor via hated-wow-mcp)

- `Blizzard_MailFrame/MailFrame.lua:1256-1274` (`SendMailButtonMixin:OnClick`): reads
  `MoneyInputFrame_GetCopper(SendMailMoney)`, then `SetSendMailCOD(0); SetSendMailMoney(0)`, and
  re-sets the money only `if SendMailSendMoneyButton:GetChecked()`; otherwise the amount goes as
  **C.O.D.** So `SetSendMailMoney(c)` is discarded at Send time, and with the radio off a filled
  input frame is mailed as C.O.D.
- `MailFrame.lua:1489` fills the input frame with `MoneyInputFrame_SetCopper(SendMailMoney, n)`;
  the function lives in `Blizzard_MoneyFrame/Mainline/MoneyInputFrame.lua:53` (`GetCopper` at :29).

## Card correction: the radio is `SendMailSendMoneyButton`, not `SendMailMoneyButton`

`MailFrame.xml:744` — `SendMailMoneyButton` is a plain **Frame** (the container around the money
boxes, parent of `SendMailMoneyText`/`SendMailMoney`); it has no `SetChecked`. The Send Money radio is
the CheckButton `SendMailSendMoneyButton` (`MailFrame.xml:772`, id 1); `SendMailCODButton` is id 2
(`:782`). The card's own quoted Blizzard code uses `SendMailSendMoneyButton`. The code uses that name;
following the card's `SendMailMoneyButton` literally would pcall-fail and tick nothing.
`SetChecked`/`GetChecked` exist on 16001 (`SimpleCheckboxAPI`, wow_api_search flavor forever).
`MoneyInputFrame_SetCopper` has no API-index entry (it is a Blizzard UI function, not a C API); its
source above is the proof it exists on Forever.

## What `Mail:FillMoney` does now (`Logic/Mail.lua`)

1. Refuses as before (no recipient, 0 copper, self-mail, mailbox closed, combat, no name box).
2. Ticks `SendMailSendMoneyButton` (guarded by `InCombatLockdown`, via `ns.PCall`, read back with
   `GetChecked`). If the radio exists and will not tick: **refuse, do not place the amount** (it
   would be mailed as C.O.D.). No radio frame at all = nothing to tick, carry on.
3. `MoneyInputFrame_SetCopper(SendMailMoney, copper)`; only if that global (or `SendMailMoney`) is
   missing, or it throws, the three boxes `SendMailMoneyGold/Silver/Copper:SetText`.
4. Reads the input frame back (`MoneyInputFrame_GetCopper`, else the boxes). If it does not hold
   the amount: refuse with what it holds, never print "ready".
5. `SetSendMailMoney(copper)` only when there is no input frame to fill (last-ditch; Blizzard
   overwrites it at Send). A throwing setter is now a refusal instead of a false "ready".
6. `Mail.lastMoney` = `{ method = "inputframe"|"setter"|"none", via, radio, readback, inputErr, ... }`.

`/qm debug mail` money line now reads, e.g. (harness output, 1 copper):

    money      : method=inputframe copper=1 to=Brigid  via=MoneyInputFrame_SetCopper radio=ticked readback=1

The full `/qm debug` money section also shows `inputCopper=` (what Send would read right now).
Never sends: `SendMail`/`SendMailFrame_SendMail` are spies in the suite and are asserted uncalled.
`SendMailCODButton` is never written (asserted: 0 `SetChecked` calls on it).

## Evidence (this machine; the game was not run)

Harness dir: `tools/harness` (same `harness.lua`/`debug.lua`/`run.js`/`check.js` as
`scratch/luacheck`; `autocomplete.lua` differs there, counts below are `tools/harness`).

    node check.js  <repo>/src/Quartermaster                          14 ok, 0 failed
    node run.js ... harness.lua                                      0 failure(s)
    node run.js ... harness.lua autocomplete.lua                     85 PASS, 0 FAIL  (unchanged)
    node run.js ... harness.lua debug.lua                            101 PASS, 0 FAIL (unchanged)
    node run.js ... harness.lua mailmoney.lua                        58 PASS, 0 FAIL  (new, QM-007)
    node tools/mcp-lint.js                                           Mail.lua: no issues (Forever)

`mailmoney.lua` models Blizzard's page from the source above (including `pressSend()`, a
transliteration of `OnClick`), so a setter-only fix fails it: scenario [0] proves the stub discards
the setter value and reads the input frame, and that radio-off would send the same amount as C.O.D.
Card checks: [1] setter stores / input frame is truth -> `MoneyInputFrame_SetCopper` called, radio
ticked, Send would mail 12345 money / 0 COD; [2] 1 copper -> 1c; [3] `MoneyInputFrame_SetCopper`
absent -> boxes, no error (with and without `MoneyInputFrame_GetCopper`).

Mutants (copied src in `scratch/qm-mut/qm007-*`, one `sed` each, all turn the suite red):

| mutant | result |
|---|---|
| radio name -> `SendMailMoneyButton` (the card's name) | FAIL (6+ checks) |
| never call `MoneyInputFrame_SetCopper` | FAIL |
| always take the setter branch | FAIL |
| drop the read-back refusal | FAIL (3) |
| drop the in-combat guard on the radio | FAIL (3) |
| drop the "radio would not tick" refusal | FAIL (5) |

## Not proven here

- Behaviour in the real client (the `MoneyInputFrame` boxes accepting `SetNumber` from addon code,
  the radio staying ticked until Send, the alt receiving 1c).
- If the C.O.D. radio was already ticked, ticking Send Money leaves both ticked and the label on
  "C.O.D. Amount" (Blizzard's click handler would untick it; we may not touch COD). Send still takes
  the Send Money branch (`GetChecked` on the money radio decides). Cosmetic, only with items attached.

## In-game acceptance (user-run, at a mailbox, bank alt = `<alt>`)

    /run Quartermaster.Mail:FillMoney("<alt>", 1)
    /qm debug mail

Expect the money line `method=inputframe copper=1 ... via=MoneyInputFrame_SetCopper radio=ticked
readback=1` and the mail page showing 0g 0s 1c with Send Money ticked. Press Send yourself; the alt
should receive 1c. Paste the `/qm debug mail` block on the card. (The Gold window's "mail extra"
button reaches the same function.)
