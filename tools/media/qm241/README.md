# QM-241 — the CAP WATCH render

`qm241-capwatch-064.png` — the auction panel with the CAP WATCH block drawn, at
the player's **own UI scale (0.64)** and in his own face (EllesmereUI's
Expressway, staged by `tools/wowlua/stage.sh` since QM-235). Produced by:

    bash tools/media/render-qm241.sh

What is in the picture: the panel's header band (`AUCTION HOUSE · 2 items`), then
the CAP WATCH caption and its two rows — `1s 5c <= 4s (need 40)` over
`6s 30c <= 12s (need 20)`, biggest gap first — then the pile's `SELL THIS` block
and the footer hint. The block sits in the panel's own stack, between the
shortfall (floor) block and the pile, at the width the pile uses.

What it proves: the caption and the rows are BUILT and drawn where the panel's
layout puts them, the sentence fits on one line at 0.64 with the name never
crammed against it, the `<=` renders as two ASCII characters (not tofu), and the
numbers are the ORDERS row's own formatter (`O.ShortCoin`) — `1s 5c`, not `1s 05c`.

What it does NOT prove: that the block looks right. This host has no client CASC,
so item icons and template art are the emulator's magenta placeholders, and a
render is never a before/after to the player — the look is judged in his client,
from a zip.

The test that draws it (`tools/wowlua/tests/qm241-ts064.test.wowlua`) also
ASSERTS the run: two rows, gap order, the exact sentence text, one caption above
the first row, and `UIParent:GetEffectiveScale() == 0.64`, so a panel that drew
nothing is a red run, not a blank PNG. The rules themselves (strictly-below,
`== cap` never listed, no cap never listed, the five-row cap) are pinned in the
stub suite `tools/harness/ahpanel.lua` block [18] with two mutants
(`tools/harness/mutate-qm241.py`).

Fixture note: the emulator has no Midas addon, so the test stubs the public API
v1 global (`MidasAPI`) that `Data/Prices.lua` reads — `IsReady` true,
`GetFairPrice(item)` in copper. Prices: Copper Ore 6s 30c under a 12s cap, Light
Leather 1s 5c under a 4s cap. The ORDERS feature flag is turned on the way the
player turns it on (`Orders.SetFlag(true)`), because the store answers empty
while it is off.
