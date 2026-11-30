# QM-039 evidence — gold chart: stacked bars per character + details section

Card: `t_e6ad059d` (file spec `kanban/cards/QM-039.md`). Tree only: **no deploy, no commit, no tag, no version bump**
(`## Version` and `ns.version` stay `0.24.0`, HEAD stays `6283335` / `v0.24.0`).

## 1. How `total` was computed before this card (the question the card asked first)

`Gold.Sample` wrote `row.total = Gold.Total()`, and `Gold.Total()` summed one **last-known purse per
character** over the account ledger `ns.db.gold[name] = { copper, at }`. So `total` was **never this
character's `GetMoney()`** — it has always been the account's sum of per-toon last-known purses.

That means the field meaning did not have to change. What changed is that the sample now *carries the
breakdown the sum is made of*, and `total` is computed from it (`Gold.SumPer(per)`), so the number
above the bars and the bands in the bars are one quantity by construction:

    per  = { [toon] = copper }   -- this character refreshed from GetMoney() at sample time,
                                 -- every other character carried from the ledger
    total = exact integer sum of per          (chars = number of keys)

`/qm debug`'s `goldgraph` line now ends with `| total=sum(per) seen=N per=Name=1234,Name=567,...`
(richest first, 5 names then `+N`), which is where the field meaning is documented for the player.

## 2. Ledger decision — deviation from the card, stated

The card asked for a new ledger `ns.db.goldSeen[name] = { c = copper, t = epoch }`. **That ledger already
exists** as `ns.db.gold[name] = { copper, at }`: written by `Gold.Record` on login / `PLAYER_MONEY`,
never pruned, read by the gold-keep rule, the who-is-who boxes and `/qm gold`. Adding a second copy with
different key names would be a second source of truth that can drift from the first.

So `ns.db.gold` **is** the per-toon ledger, documented in `Logic/Gold.lua`'s `Gold.Record` comment, and
the card's write points were filled in around it:

| write point | where |
|---|---|
| login | `PLAYER_LOGIN` → `GoldGraph.Take` → `Gold.Record` |
| window open / reveal | `GoldGraph.Draw` → `Gold.Record` (new in this card) |
| every sample tick | `Gold.Sample` → `Gold.Record(money)` before building `per` (new) |
| `PLAYER_LOGOUT` | the sampler's boot frame records and takes **no** sample (new) |

`Gold.Record` no longer fabricates a `0` when `GetMoney` is unreadable: it writes nothing (a made-up 0
would be indistinguishable from a real empty purse, and would put a phantom band in the chart).

## 3. What ships

- `Logic/Gold.lua` — `Gold.Per(charCopper)`, `Gold.SumPer(per)`, `Gold.Seen()` (names alphabetical +
  `at` + last-known copper), `Gold.Ago(t, now)` (`never` / `just now` / `5m ago` / `2h ago` / `3d ago`),
  `Gold.Total()` = `SumPer(Per(GetMoney()))`, `Gold.Record(copper)` (both ledgers' single writer),
  `Sample` writes `per` and derives `total`, `Bucket` carries `per` through downsampling.
- `UI/GoldGraph.lua` — `GoldGraph.Stack(bar, barH)` (one segment per character, alphabetical, heights are
  differences of cumulative fractions so they sum **exactly** to the bar), `GoldGraph.SegColor(...)`
  (palette step by stable slot; the live toon on `Skin.Accent()`; a toon last seen outside the window at
  **half** its step), `GoldGraph.Slots`, `GoldGraph.DetailRows`, `GoldGraph.SummaryText`,
  `GoldGraph.DrawDetails`. Bars are drawn as segment textures on the existing bar hit-frames; a legacy
  sample (no `per`) draws one neutral band. The details section (`QuartermasterGoldDetail`) sits between
  the plot and the footer: `swatch · name · gold · share · last seen`, then
  `account 1,000g · 3 samples · 7d` and the `.41` footnote. The plot is a fixed 283 px (height does not
  move when a toon appears); the section holds 6 rows and turns the 6th into `+N more toon(s)` beyond
  that. Hover lights the whole stack and adds up to 4 per-character tooltip lines after the existing one.
  A `Skin.OnRefresh` hook repaints on a live accent change; **no `OnUpdate`** anywhere in the file.
- `Logic/Debug.lua` — `per=` / `seen=` / `total=sum(per)` tokens on the goldgraph line.
- `UI/Skin.lua` — the accent rule comment gains job 4 ("you are here": the live character's segment).
  Comment only, no code.
- `tools/harness/goldgraph.lua` — 5 new blocks (below). `tools/harness/mutate-qm039.py` — 5 mutants.

## 4. Gate (real output, this tree, after the sibling cards' in-flight writes settled)

    node check.js <src>          20 ok, 0 failed; highest upvalue 38 (UI/Main.lua), locals 158/200
                                 UI/GoldGraph.lua 24 upvalues / 42 locals; Logic/Debug.lua 9 / 65
    bash tools/harness/compile51.sh <src>     compiled ok=20 FAIL=0   (real Lua 5.1)
    bash tools/harness/toccheck.sh <src>      OK 20 files listed, every one on disk, every .lua listed
    node tools/mcp-lint.js                    0 error(s), 0 warning(s), 5 note(s) across 812 lines
    bash tools/harness/countall.sh <src> <prefix>   TOTAL ok=1967 fail=0
        autocomplete 117/0  debug 104/0  mailmoney 63/0  ux1 167/0  ux2 148/0  ux3 70/0
        splitstack 48/0  syndicator 41/0  qm014 28/0  qm016 61/0  qm017 35/0  qm018 58/0
        qm019 109/0  qm020a 83/0  qm020b 69/0  ux4 125/0  api16001 26/0  qm021 63/0
        qm022 80/0  qm029 53/0  prices 38/0  goldgraph 122/0  tabs 84/0  font 29/0
        euitheme 87/0  harness 59/0

`goldgraph.lua` grew from 69 checks to **122**, all green.

Honest note on an intermediate run: an earlier gate pass (17:13–17:19) showed 19 FAILs across
ux1/ux3/splitstack/qm014/qm016/qm021/qm029/tabs/font/euitheme. They were **sibling cards mid-flight**
(QM-037 writing `Main.lua`/`Skin.lua`/`euitheme.lua`/`font.lua`, QM-041 writing `Prices.lua`/`Judge.lua`
at 17:17–17:21): every one of those FAILs names QM-037's changes (the `FILL` uppercase CTA label, its
10.5 px size, the 23rd token `onAccent`, the removed footer Settings button, the Fill accent *fill*).
Once those workers finished their own re-pins the same suites read 0 fail with my files unchanged — the
proof is the identical suite list and my untouched `git diff` for `Logic/Gold.lua`, `UI/GoldGraph.lua`,
`Logic/Debug.lua`.

## 5. Suite coverage (what pins each promise)

- `[6]` data: `per.A == GetMoney()`, `per.B == goldSeen`, `total == sum(per)` summed **independently in
  the suite**, `chars`, a never-seen toon adds **no key**, `Gold.Per()` vs `Gold.Per(live)`, `Total()`,
  `Seen()` alphabetical + timestamps, `Ago` ladder, `Bucket` keeps `per`, a cold toon stays in the ledger.
- `[7]` geometry: 3 toons, heights sum to the bar within 1e-6, proportional, a 0-copper toon has `h == 0`,
  segments stack without overlapping, an odd height (101) still sums exactly, all-zero `per` fills the bar,
  a legacy sample and an empty `per` are one neutral band.
- `[8]` drawing: 4 keys → 4 segments of which 3 visible, drawn heights sum to the bar, palette step 1 =
  `.55`, a 20-day-old toon in the **7d** window at `.30/2 = .15`, the live toon on `Skin.Accent()` at the
  primary text alpha, and the same shades after a tab round-trip.
- `[9]` details: 4 rows for 4 toons, shares 60.0/30.0/10.0/0.0 summing to 100 ±0.5, the four purses,
  `just now` / `2h ago` / `20d ago` / `never`, the summary line, the footnote text **and** its `.41` alpha
  read from `Skin.T.textSection`, the `+N more toon` overflow at 9 toons, and a legacy history that draws
  one band per bar and is never rewritten (no `per` added, totals untouched).
- `[10]` events: `PLAYER_LOGOUT` records and takes no sample, a reveal refreshes the ledger, `/qm debug`
  prints `total=sum(per) seen=2 per=…`.
- Re-pinned deliberately: `[1]`'s empty-account case is now "no purse known **anywhere**" (empty ledger +
  unreadable `GetMoney`), with a positive control that an empty ledger plus a live purse **does** sample;
  `drawnBars()` in the suite sums a bar's visible segments (a bar is a stack).

## 6. Mutants — `python3 tools/harness/mutate-qm039.py`

    baseline goldgraph.lua 122 PASS / 0 FAIL
    i   per-ignored-single-band        CAUGHT  [7] one segment per character, ...
    ii  segments-do-not-sum            CAUGHT  [7] the segment heights sum to the bar height within 1e-6
    iii stale-at-full-alpha            CAUGHT  [8] a toon not seen in the 7d window draws at HALF its step
    iv  total-not-the-sum              CAUGHT  [6] ...and its total is exactly the sum of per
    v   reveal-does-not-record         CAUGHT  [10] revealing the GOLD page refreshes the ledger too
    5 of 5 mutants CAUGHT

## 7. Player-facing acceptance (the user's, unvalidated here)

1. `/qm gold graph` (or Settings → Graph) on the GOLD tab: every bar is now a stack of shades, one per
   character, bottom-up in alphabetical order, your own band in the accent.
2. Under the plot: one row per character — swatch, name, gold, share %, last seen — then
   `account … · N samples · 7d` and the footnote *account total is the sum of each character's last-known
   gold*.
3. Hover a bar: the stack turns white and the tooltip lists the characters (up to 4).
4. A character you have not logged in for over a week (with `7d` selected) draws at half strength.

**Not validated in game:** exact pixel spacing of the details section and the plot's new 283 px height
(offline stub cannot see the real font metrics). That is the one thing to eyeball on the screenshot.
