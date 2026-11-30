# QM-031 evidence — who-is-who keeps only the bank alt

Card: `kanban/cards/QM-031.md` · DB task `t_76ebaebe` · tree only: **not deployed, not committed,
not tagged, version still 0.21.0** (`Quartermaster.toc` and `ns.version` untouched).

## What changed

| File | Change |
|---|---|
| `Data/Professions.lua` | `Professions.ROLES` is the bank alt alone. Deleted `SUBCLASS_TO_PROF`, `SUBCLASS_TO_ROLE`, `PROF_KEY` (they only mapped a trade-good subclass to a profession role key that no longer exists). `TRADE_GOODS` stays — `Judge` reads it. |
| `Core/Core.lua` | Deleted `SKILLLINE_ROLE` / `ns.SKILLLINE_ROLE`, `ns.MyProfessions`, `ns.FillRolesFromProfessions`, the `PLAYER_LOGIN` filler frame and its "recorded this toon's professions" chat line. |
| `Logic/Alts.lua` | `Alts:Assigned()` reads `(Professions.ROLES or {})` so an empty/missing list is an empty result, not an error. `Alts:Set` still gates on `ROLE_BY_PROF`, so any profession key is refused (`false`) and writes nothing. `ns.db.roles` untouched on disk. |
| `Logic/Debug.lua` | `ROLE_ORDER` is `{ bank }`; `Roles()` is ONE line `bank=<name|->` and the `(professions=…)` column and the `GetProfessions`/`GetProfessionInfo` read are gone. |
| `UI/Settings.lua` | One box (`QuartermasterRole_bank`), same autocomplete / Enter / clear. Deleted the "Profession routing is off" note and the "Use this toon's skills" button. `Settings:Candidates()` = the bank alt + `ns.db.known` (no longer every value in `ns.db.roles`). `DebugReport`/`DebugOpen` default to the bank box. Frame stays 700x620 for the QM-032 tabs card. No `SetBackdrop` outside the existing skinned/fallback branches. |
| `UI/Main.lua` | `MailCandidates()` = bank alt + `ns.db.known`; it no longer dumps every value of `ns.db.roles`, so a stale profession entry is not a mail target. The row menu's "Mail to …" list is built from that same candidate list (the bank entry keeps its `(bank)` suffix). `Main.NextVerdict` was removed by a bad patch mid-edit and restored byte-for-byte before any suite ran. |
| `Logic/Syndicator.lua` | `KnownNames()` adds `db.roles.bank` only, so a stale profession entry cannot enter the floor shortfall roster. |
| `Logic/Judge.lua` | Comment only (the QM-023 note claimed the profession tables still drive the page). |

**What a "Mail to …" list offers now** (for the next reader): the bank alt plus the names in
`ns.db.known` (a name typed once in the box, `/qm who <Name>`, a character recorded at login, a mail
sender) — never the toon you are on, never a stale `ns.db.roles` profession entry. The bank alt is
always first and is labelled `(bank)`.

## Deleted vs left alone

- Deleted: the six profession boxes, the routing note, the "Use this toon's skills" button, the
  client-side profession fill (functions + login frame + chat line), the `professions=` debug column,
  the skillLine id list, the subclass→profession tables.
- Left alone deliberately: `ns.db.roles` and its `bank` key; any old profession entries in that table
  (the save is never migrated or pruned — nothing reads them); `Professions.TRADE_GOODS`;
  `Alts:Toon`/`IsMe`/`Bank` (they read by key and are what the bank alt, the gold rule, the floor and
  the AH destination use).

## Re-pinned checks (deliberate, with the reason)

| Suite | Old check | New check | Why |
|---|---|---|---|
| `autocomplete` | "role box exists" (`QuartermasterRole_leatherworking`) | "the bank-alt role box exists" + "exactly one role box on the page (the bank alt)" + "no profession box exists" | the leatherworking box no longer exists |
| `autocomplete` | "clicking a row saves the role" (leatherworking) | "clicking a row saves the bank alt role" | the pick has one role to save |
| `autocomplete` | "a typed name outside the pool still saves" (leatherworking) | same name, bank key | as above |
| `autocomplete` | Tab/Down cases used the alchemy and bank boxes | both drive the one bank box | no second box to drive |
| `autocomplete` | `DebugOpen("leatherworking")` | `DebugOpen("bank")` | the debug probe follows the box that exists |
| `harness` | "roles saved" (blacksmithing) | "the bank alt saves" + "`Alts:Set('tailor')` is refused" + "Assigned carries the bank alt alone" + "Assigned survives an empty role list" | the card's four role promises |
| `harness` | "autocomplete offers your role names" | "autocomplete offers the bank alt and your known names" | the pool source changed |
| `harness` | "typing 'mara' finds your alchemist" | "typing 'mara' finds a known name" | alchemist role gone; the name is a remembered one |
| `harness` | "reads this character's professions from the client" + "fills an empty role …" | "`ns.MyProfessions` is gone", "`ns.FillRolesFromProfessions` is gone", "`ns.SKILLLINE_ROLE` is gone", "the `PLAYER_LOGIN` filler is gone (it records no professions)", "login left the bank alt alone" | the feature is deleted, not unused |
| `harness` | "cloth with a tailor set is sold on the AH" (`Alts:Set("tailoring", …)`) | "a stale tailor entry routes nothing" — the entry is written straight into `ns.db.roles`, the way an old save carries it | `Alts:Set` refuses the key now, so the fixture must model the SAVE, not the page |
| `harness` | — | "a stale profession entry is not offered as a mail target" | pins the `MailCandidates` hunk |
| `debug` | "no roles prints dashes" (7 cells) | "no roles prints one dash for the bank alt" + "no professions column in the dump" | one cell, column deleted |
| `debug` | "roles line names the blacksmith" | "roles line names the bank alt" (`bank=Brigid`) | the only role left |
| `ux3` [13] | "the page is the 700x620 the QM-023 note line needs" | "the page keeps its 700x620 (held for the QM-032 tabs card)" | same size, the reason changed |
| `ux3` [13] | "the QM-023 note line is drawn" + "the role boxes are still on the page" | "the profession-routing note is gone" + "positive control: the Bank alt box is still drawn" + "no profession box is on the page" | the note and the boxes are deleted |
| `ux1` [3] | "never the toon you are on" via `Alts:Set("blacksmithing", "Nocturne")` | same promise via a remembered name `Nocturne` in `ns.db.known` | profession role gone; the real path is the candidate list |
| `ux1` [6] | menu labels incl. "Mail to Zephyrine" from a profession role | same labels, the name now comes from `ns.db.known` | the row menu reads `MailCandidates()` |
| `ux2` [3]/[4] | bulk-menu labels and "3 toons opens the menu" from profession roles | same, names in `ns.db.known`; the "one candidate" fixture clears `known` | same reason |
| `qm016` [3]/[5]/[6] | `Alts:Set("enchanting", …)` | `ns.db.roles.enchanting = …` (a stale save entry) | the check is "a configured enchanter changes nothing"; it must still configure one |
| `qm019` | `Alts:Set("blacksmithing", "Brigid")` | removed (comment says why) | the call is a silent no-op now; the panel rule it protects is unaffected |

`qm017`, `qm018`, `qm020a`, `qm020b`, `qm029`, `ux4`, `splitstack`, `syndicator`, `mailmoney`,
`goldgraph`, `qm014`, `qm021`, `qm022`, `api16001` needed no change: they already used the bank alt
alone or drive `Judge:SetOverride`, which is still a real player path.

## Gate (real output)

```
node check.js src/Quartermaster        19 ok, 0 failed; upvalue max 38 (UI/Main.lua; limit 60, target 40)
bash tools/harness/compile51.sh ...    compiled ok=19 FAIL=0      (REAL Lua 5.1 via lupa)
bash tools/harness/countall.sh ...     TOTAL ok=1661 fail=0        (22 suites + harness)
node tools/mcp-lint.js                 0 error / 0 warning on 19 files
```

Per-suite: autocomplete 117, debug 104, mailmoney 63, ux1 153, ux2 148, ux3 70, splitstack 48,
syndicator 41, qm014 28, qm016 51, qm017 35, qm018 58, qm019 109, qm020a 83, qm020b 69, ux4 128,
api16001 26, qm021 63, qm022 80, qm029 53, goldgraph 76, harness 58 — all 0 FAIL (baseline before the
card: 1646 ok / 0 fail, so +15 net checks).

Gate file: `scratch/qm031-gate.txt` (prefix owned by this card).

## Mutants — `tools/harness/mutate-qm031.py`

```
baseline autocomplete.lua 117 PASS / 0 FAIL
baseline harness.lua      58 PASS / 0 FAIL
A bank-box-stops-saving    CAUGHT  named: FAIL  QM-031: the bank alt box saves on Enter  :: nil
B profession-box-back      CAUGHT  named: FAIL  QM-031: exactly one role box on the page …  :: QuartermasterRole_bank,QuartermasterRole_tailoring
C login-filler-back        CAUGHT  named: FAIL  QM-031: the PLAYER_LOGIN filler is gone (it records no professions)  :: recorded this toon's professions
3 of 3 mutants CAUGHT
```

C restores the deleted `Core.lua` block verbatim (skillLine table, `MyProfessions`,
`FillRolesFromProfessions`, the `PLAYER_LOGIN` frame). The harness stub still answers
`GetProfessions`/`GetProfessionInfo` for exactly this case — with the stub removed, a revived filler
would return early and the mutant would survive for the wrong reason.

## Not verifiable offline

- The rendered page (one box, no gap where the six boxes were) — the stub records no geometry.
- Anything about the live `ns.db.roles` on his account: entries are left as they are, and the only way
  to confirm nothing reads them is the stale-entry checks above.

**In-game acceptance for the player:** `/reload`, then `/qms`: one **Bank alt** box under WHO IS WHO,
chips list known names, no profession boxes, no "profession routing is off" line, and the Gold column
unchanged. `/qm debug` shows `roles      : bank=<you set>` with no `professions=` token.
