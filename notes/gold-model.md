# The gold model (decided 2026-12-01, after the 0.26.4–0.26.6 round)

Player decisions, in his words where they matter. This file is the reference; the code should not
need to be read to know what the model *is*.

## 1. The account total is the sum of purses. Nothing else.

- **Money in a mailbox is not counted.** It is in nobody's purse, so the total excludes it.
- **Auction deposits are already deducted** — posting spends the gold, so no code is needed; the line
  dips when you post and rises when you collect.
- Mail attachments are **all-or-nothing**; there is no partial collection to model.

## 2. A transfer between your own characters must not look like a dip.

- On a witnessed send to a tracked character, credit the destination **optimistically** — one
  accumulator per toon in `ns.db`, *not* a list of transfers.
- The next time that purse is actually read, the guess is **replaced** by the real number.
- **30-day expiry**, reported once, so a returned mail cannot inflate the total forever.
- No hollow cap, no "not counted" footer, no per-transfer ledger. That machinery was QM-060 and it was
  the overcomplication the player rejected.

## 3. Facteur owns the purse ledger; Syndicator is out of the gold path.

**This reverses the 2026-11-30 ruling "gold comes from Syndicator only — QM stops tracking amounts
itself".** Do not re-litigate it; the reasons:

- Two sources disagreed in front of the player ("syndicator data indicates otherwise").
- The dependency only ever covered a read that Facteur can do itself: `GetMoney()` for the logged-in
  toon, stored per character with a timestamp and a source.
- **No seed.** The player rejected a one-time import that would keep the dependency around for a single
  use. Characters appear the first time they are logged in with the build; until then they are absent,
  not zero.
- **History survives the cut**: every sample already stores its per-toon split
  (`Logic/Gold.lua:491-492`, `:527-528` write `per = per`), so past stacked bars keep their segments.
  Do not write a migration or an "unknown split" fallback.
- Syndicator stays for **item/inventory hints** (`ns.Synd.Short`, `Debug.lua`) — a different feature.

## 4. Chart states, deliberately few

| state | meaning | drawing |
|---|---|---|
| measured | a real reading | normal stacked bar |
| carried | no sample after the first reading | normal bar, previous total carried forward |
| no sample before the first reading | nothing to carry | 2 px dash |

Ghost styling was rejected ("get rid of the ghost bars"). The `carried` flag survives in the data for
one reason only: **the projection fits measured points only** — constant carried values would drag the
least-squares slope flat and produce a confident, wrong ETA. Same pixels either way.

## 5. The projection (QM-063)

Least squares on **real timestamps**, never bucket index (samples are irregular). Refuses to answer when
it would lie: fewer than 3 measured samples or under 6 h of span → `need more history`; slope inside the
noise floor → `no growth`; negative → `falling`; above 365 days → `over a year`; under 5 samples the
answer is prefixed `~` and called rough.

## Card chain that implements this

`QM-063` projection → `QM-064` bar contrast / hover hue / visible header logo → `QM-065` plain
carry-forward → `QM-066` optimistic credit, ledger deleted → `QM-067` own the ledger, cut Syndicator.
Each is chained on `Logic/Gold.lua` + `UI/GoldGraph.lua`: one worker on those files at a time.
