# QM-024 — "the vendor panel only opens on the second try"

Card: `t_acbbf945` (`kanban/cards/QM-024.md`). Worker: mcnabb. No deploy, commit, tag or version bump.

## What was actually wrong

Two defects, one headline:

1. **Cold item cache, no refresh trigger (the headline).** `MERCHANT_SHOW` arrives while the client's
   item cache is still cold: `C_Item.GetItemInfo` answered nil for 38 of 46 bag items in the player's own
   `/qm debug` paste (client 1.60.1, 0.20.0), with the panel `shown=true side=RIGHT` and `vendRows=0`.
   The stacks were in the bags but unclassifiable, so the first draw was all `look` rows. Nothing in
   `src/` listened to `ITEM_DATA_LOAD_RESULT` (payload `itemID, success`; `wow_api_event_search`,
   flavor forever), so the panel stayed empty until the vendor was reopened on a warm cache.
2. **Placement before layout (secondary hardening).** `Rect(MerchantFrame)` can be nil *or 0x0* for a
   frame or two after `MERCHANT_SHOW`. A nil rect parked the panel at the screen edge for the rest of the
   session; a 0x0 rect (width/height 0 is a real rectangle to the old code) anchored a 300px panel at the
   bottom-left of the screen. Nothing re-placed it.

## The fix (src)

`UI/Vendor.lua`
- `ITEM_DATA_LOAD_RESULT` is registered on the panel's existing boot frame (no new file, no `Main.lua`
  hunk). `Vendor.ItemLoaded(itemID, success)` ignores `success == false`, counts hits and coalesces a
  burst into **one** `C_Timer.After(0.2, CacheRun)`; `CacheRun` redraws the open panel and calls
  `ns.Main.Refresh()` (which re-scans and draws only while the /qm window is up). So a cold cache settles
  in both views without a second open, and a closed window costs nothing.
- `Rect()` treats `width <= 0 or height <= 0` as "not laid out yet", exactly like nil.
- `Place()` = `PlaceNow()` (idempotent, cheap) + a bounded OnUpdate retry (60 ticks ≈ 1 s) armed only
  while `state.anchored == "screen"` and the player has not dragged the panel. It stops the moment the
  panel anchors to the merchant frame, on drag, on `MERCHANT_CLOSED`, or when the tick budget runs out.
- `Vendor:Open()` asks for one deferred `Place()` (`C_Timer.After(0, ...)`) because the client lays the
  merchant window out on the frame after the event.
- `Vendor.Info()` gained `anchored` (already present), `retryTicks`, `cacheHits`, `cacheScans`.

`Logic/Debug.lua` — the `vendor :` line now carries `anchored=`, `retry=` and `cache=<hits>/<scans>`;
existing keys untouched.

## Evidence (commands + real output)

```
bash tools/harness/countall.sh            -> 20 suites, TOTAL ok=1416 fail=0   (qm019 ok=80 fail=0)
node check.js src/Quartermaster           -> 18 ok, 0 failed; UI\Vendor.lua upvalues 20/60, locals 49/200
bash tools/harness/compile51.sh <src>     -> compiled ok=18 FAIL=0
node tools/mcp-lint.js                    -> 0 error(s), 0 warning(s)
bash tools/harness/mutate-qm019.sh qm024  -> 17/17 CAUGHT (no APPLY FAILED, no SYNTAX broken)
```

### Anchor points the suite asserts
- beside the vendor, right: `SetPoint("TOPLEFT", MerchantFrame, "TOPRIGHT", 8, 0)`
  — asserted as point args `TOPLEFT,<MerchantFrame>,TOPRIGHT,8,0` **and** `anchorFrame() == MerchantFrame`.
- beside the vendor, left: `SetPoint("TOPRIGHT", MerchantFrame, "TOPLEFT", -8, 0)`.
- fallback spot: `SetPoint("TOPRIGHT", UIParent, "TOPRIGHT", -4, -140)` — `anchorFrame() == UIParent`.

### New qm019 blocks
`[9]` cold cache -> empty panel -> `ITEM_DATA_LOAD_RESULT` -> 2 vend rows **without reopening**; burst of
10 events = 1 rescan; `success == false` = 0 rescans.
`[10]` the same for /qm: no vendor section cold, section with 2 rows after the event.
`[11]` nil rect -> parked at the edge + retry armed -> real rect -> anchored to MerchantFrame on its right
edge and the OnUpdate removed.
`[12]` 0x0 rect -> treated as not laid out -> retry anchors once real.
`[13]` merchant that never lays out -> stays `anchored=screen`, retry gone after <= 62 ticks.

### Mutant FAIL lines (the six QM-024 ones)

```
zerorect: CAUGHT (1 FAIL)
    FAIL  [12] a 0x0 merchant rect is not a rectangle to anchor to  :: merchant / table: 0x71b7
stickyfallback: CAUGHT (1 FAIL)
    FAIL  [11] ...and arms a bounded retry  :: nil
noretry: CAUGHT (5 FAIL)
    FAIL  [11] the retry anchors the panel to the MERCHANT frame, not UIParent  :: screen / table: 0x6c
    FAIL  [11] ...on the vendor's right edge  :: TOPRIGHT,table: 0x6c,TOPRIGHT,-4,-140
cacheevent: CAUGHT (6 FAIL)
    FAIL  [9] the vend rows appear WITHOUT reopening the vendor  :: 0
    FAIL  [9] ...through one rescan  :: 0
cacheclosed: CAUGHT (2 FAIL)
    FAIL  [9] the vend rows appear WITHOUT reopening the vendor  :: 0
    FAIL  [9] ...with the count and price the warm cache gives
cachedebounce: CAUGHT (1 FAIL)
    FAIL  [9] ...and lands as exactly ONE rescan  :: 11
```

`mutate-qm019.sh` also gained repairs for two mutants whose patterns had drifted (`combat`, `vendoropen`
— both APPLY FAILED before this card) and lost `mut_redraw`, whose target (`Vendor.Draw()` inline after a
sale) was removed in 0.19.5.

## Still unvalidated in game

The user's acceptance: open a vendor for the first time after a `/reload` and see the VEND list fill in by
itself (no second open), and a `/qm debug` paste showing `anchored=merchant` with `cache=<n>/<1..n>`.
