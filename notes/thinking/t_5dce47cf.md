# t_5dce47cf — QM-239 (feature): the session digest

> Number collision: `notes/thinking/QM-239.md` belongs to the dismantled harness card
> (t_0f754c12, merged 3ecac40). This feature card is ALSO numbered QM-239 on the
> board; the ledger lives under the task id so neither history is rewritten.
> PM should renumber this card (QM-243 is free) before it ships.

- 06:41 resumed a worktree left by seven crashed attempts (exit 130, owner admission
  `service_identity_unverified`): Digest.lua, digest.lua, mutate-qm239.py and the
  Credits/Main/Settings/toc/harness hunks were all already on disk. Read every one
  before touching anything — no restart from scratch.
- 06:43 first real run on the inherited tree: `digest.lua` 46 PASS / 0 FAIL from
  tools/harness with the durable NODE_PATH. That is the card's pins 1-7 plus the
  Settings toggle pins from the player's scope comment.
- 06:45 checked every source the digest claims against the module that owns it, not
  against the suite: `Judge.Demand().list` (held/gap/floor/toon), `Judge.DeliveryTo`
  + `Judge.last.rows` (the Mail fill's own rows, `sendCount` on split stacks),
  `Orders.Deficits(nil,{state="open"})`, `Orders.Total` (open/units/cost; "over" rows
  excluded from cost), `Orders.ShortCoin`/`Orders.Name`/`Orders.Key`, `Prices.Unit`
  (Orders.Quote uses the SAME call, so the WATCH quote is the row's own quote, not a
  second price path), `ns.Call` accepts a string path, `ns.db` IS FacteurDB.
- 06:46 confirmed the mail-header return order against `notes/thinking/QM-126.md`
  (packageIcon, stationeryIcon, sender, subject, money, CODAmount, daysLeft,
  itemCount, wasRead, ... from MailFrame.lua:340 on this client) — the ledger reads
  positions 3/4/5/6 and never invents the failed ask (a mail cannot carry it).
- 06:47 settings layout: COL_G=330, six toon chips end at 292, so the switch at y=300
  (280 wide, x=20) and its hint at 320 sit in the band QM-199 retired — 8 px under
  the last chip, clear of the gold column and the footer at 433.
- 06:47 pre-existing, NOT fixed (out of scope, report only): `Orders.Incoming`
  destructures `subject, _, sender = GetInboxHeaderInfo(i)` — that takes the 3rd
  return (sender) as the subject and the 5th (money) as the sender, so an ORDER: mail
  can never parse. Needs its own card.
- 06:48 review smells in the inherited code, fixed here: `D.Line` had no caller and
  no suite (dead diagnostic), and the `opts` table carried `login`/`onDemand`/
  `fixture` that nothing reads plus a `scan ~= false` branch no caller could reach.
  Deleted both; `Run(now)`/`Compose(now)` are the whole surface now, and `/fac
  digest` and the login timer call them with no second argument.
- 06:49 fourth wiring: `digest` was in the toc, run.js and BOTH countall.sh lists but
  missing from runall.sh's loop. Added (runall.sh's list is otherwise stale — it still
  names seven retired gold* suites — and countall.sh stays the gate of record).
- 06:50 mutants after the cleanup: caught=4 survived=0 invalid=0 of 4 — MA (no stamp),
  MB (zero row), MC (reader ignores false), MD (login skips the gate). Re-run at 06:57
  on the final tree: identical.
- 06:51 static gate: check.js 35 ok / 0 failed (34 + Digest.lua), compile51 35/0,
  toccheck 35 files + version pair 0.29.45 (no bump), foreverrules OK.
- 06:52 first full countall: TOTAL ok=6667 fail=0; per-suite floor vs
  scratch/gate-238.txt PASS (no suite below, new `digest` 46/0, euitheme 120 -> 121).
- 06:57 the inherited "[7] the block never exceeds eight lines" was a VACUOUS pin: six
  content rows exist, so the block is header + 6 = 7 and no fixture can reach 8. Replaced
  it with `#said == 7` plus a per-index check that the six rows appear in the player's
  order. Suite still 46/0.
- 06:58 `runall.sh` cannot execute on the gateway at all (it hardcodes the Windows
  `C:/.../node_modules` and exits 2 before running anything), so the one-token suite-list
  edit is verified by inspection only — stated in the handoff. countall.sh is the gate
  here; runall.sh matters on the Windows side.
- 06:59 FINAL gate on the frozen tree (no src or harness file edited after it): countall
  TOTAL ok=6667 fail=0, floor PASS, check.js 35/0, compile51 35/0, toccheck pair OK,
  foreverrules OK, digest 46/0.
- 07:01 acceptance run through the sweep's own guard, not just the script:
  `bash tools/harness/mutations.sh mutate-qm239.py` -> `ok mutate-qm239.py caught=4
  survived=0 invalid=0 of 4 (24s)`, no ANCHOR MISSING line, so the `anchors:` header
  (D.Run, SoldLine, D.Enabled, D.Schedule) resolves against the committed source.

## Round 2 — review corrections (2026-12-13 07:2x)

- 07:15 review asked: classify sold/returned only for PROVABLY-auction mail, and drop the
  dead `wasReturned` (position 10 is x, not a returned flag). Chose the INVOICE route over a
  sender string: `GetInboxText` 5th return is isInvoice, `GetInboxInvoiceInfo` answers
  "seller"/"buyer" (QM-126:9, shipped MailFrame.lua:573-578). A sender string is localized and
  the addon's own Mail fill main->alt would still read as an auction sender.
- 07:18 `InboxHeader` now reads only the 7 returns it uses (packageIcon, stationeryIcon, sender,
  subject, money, COD) and its comment carries the client's real 15-return order from QM-126:10.
- 07:20 the classifier is TRI-state, not bi-state: `InboxKind` returns nil when the client has
  not answered the invoice yet, and the witness then records NOTHING and fingerprints NOTHING.
  Reason: an invoice may only load when the mail is selected, so stamping such a mail "other"
  would lose a real sale forever. The skip costs one pcall per open and a later open records it.
  Rejected: logging unproven mail as "other" (loses sales), and accepting a `buyer` invoice as
  sold (a purchase is money spent).
- 07:22 pin 8 rewritten to the review's three cases plus two more: package (items, no invoice)
  and player gold (no invoice) are never logged; `buyer` invoice is "other"; a sale whose invoice
  the client answers on a later open IS recorded; the auction invoice still prints as pinned.
- 07:25 mutant ME (drop the two guard lines in InboxKind) added; mutate-qm239.py tuples now carry
  the target file per mutant (Digest.lua for MA-MD, Credits.lua for ME). Caught by
  "[8] a player-sent package is never logged as an auction mail": 47 PASS / 7 FAIL, rows read
  `sold,other,returned,sold,returned,sold`.
- 07:26 gate on the corrected tree: digest 54/0, mutations caught=5 survived=0 invalid=0 of 5
  (48s), countall TOTAL ok=6675 fail=0 with the per-suite floor vs scratch/base-238.tsv PASS
  (52 baseline, none below, digest the only new suite), check.js 35/0, compile51 35/0,
  toccheck pair 0.29.45 / 35 files, foreverrules OK. No version bump.
- 07:27 OWED IN-GAME PROBE (honest gap, not a defect): does this client answer
  `GetInboxText`/`GetInboxInvoiceInfo` for EVERY inbox mail, or only the one the player has
  selected? If only selected, the digest reports a sale when the mailbox is re-opened after the
  mail was read — later than ideal but never wrong. Not testable from the gateway.
