# tools/wowlua — the emulated-client UI layer

A second witness under the stub harness: the tests in `tests/` load the addon into **wowlua**, an
emulated WoW client, and check that the window is actually BUILT and DRAWN (real anchors, real
hit-tested clicks, real `GetStringWidth`, PNG output). The fengari stub suites prove decisions;
this layer catches the "white plate" class of break where every assertion is green and the addon
draws nothing.

## The pinned tool

| | |
|---|---|
| version | **0.13.17** (pinned in `ensure-wowlua.sh`, both OSes) |
| Windows asset | `wowlua-v0.13.17-x86_64-pc-windows-msvc.zip`, sha256 `9f71febf…6d772c` |
| Linux asset | `wowlua-v0.13.17-x86_64-unknown-linux-gnu.tar.gz`, sha256 `c34f26dc…d849d831` |

Bump the version and BOTH digests together, and re-bless the goldens in the same commit: a 0.x
emulator can move a screenshot matcher between releases.

## One command per OS

```sh
bash tools/wowlua/run.sh        [SRC_DIR]              # Windows (game install on the same box)
bash tools/wowlua/run-linux.sh  [SRC_DIR] [FILTER...]  # Linux, no game client needed
BLESS=1 bash tools/wowlua/run.sh [SRC_DIR]             # rewrite goldens ON THE GAME PC only
```

Both stage a throwaway package from `SRC_DIR` (default `src/Facteur`) with `stage.sh`, run
`wowlua test --flavor camelot --color never`, count `✓`/`✗` lines, and exit 1 unless **>= 1 test
ran, 0 failed and nothing failed to compile**. A zero-test run is RED, never green — that is the
`count lines, never trust an exit code` house rule, and `wowlua test` without `--flavor` exits 0
after printing nothing.

`run-linux.sh` **refuses `BLESS=1`** (exit 2): a golden is a picture of the player's client, and
this machine would bless the emulator's magenta placeholders as truth. Re-bless on the game PC.

`run-linux.sh` accepts wowlua filters, e.g. one test exactly —
`'tests/window.test.wowlua::the addon loads with no Lua error'` (the path is the one the runner
prints, so it carries the `tests/` prefix).

## Linux host requirements

Both belong to the host, not to this repo, and `ensure-wowlua.sh` handles the first one for you:

- **glibc >= 2.43.** Debian 13 ships 2.41, so the pinned libc6 `2.44-4` .deb is unpacked into
  `~/.local/facteur-tooling/glibc-2.44` and `ensure-wowlua.sh` prints a generated
  `wowlua-0.13.17-linux-x64/wowlua-run` wrapper that execs *its* loader with *its* library dir.
  The system libc is never touched. Override the location with `WOWLUA_GLIBC_ROOT`.
- **an AVX2 CPU.** A VM presented as a generic QEMU CPU (avx but no avx2) SIGILLs the prebuilt
  binary: exit 132, no output, before a single test is discovered. Present the host CPU model to
  the VM (`cpu: host` on Proxmox) — a host-side setting, not something the guest can fix. Check
  with `grep -o avx2 /proc/cpuinfo`; build from source with `-C target-cpu=x86-64` only as a last
  resort (keep the pinned version so the goldens stay valid).

The binary, the tarball and the glibc side-load all live under `~/.local/facteur-tooling/`
(override with `WOWLUA_DIR`). Nothing goes on `PATH` and nothing under a game install is written.
Delete `wowlua-0.13.17-linux-x64` to force a fresh, digest-checked fetch.

## What the run needs (game data)

`stage.sh` sets `"test": {"blizzard-ui": true}`, which makes wowlua pull Blizzard's **camelot**
FrameXML/Globals from its own cache (`~/.wowlua/cache/blizzard-ui`, fetched from
`Gethe/wow-ui-source`) — so a full game client is **not** required.

What the gateway DOES have since 2026-12-12 is the player's own **fonts**: 20 TTFs staged at
`~/.wowlua/wowpath` (his client's `Fonts/`), which `run-linux.sh` hands to wowlua as
`WOWLUA_WOW_PATH` when no path was given. Every font **measurement** on this machine is then the
one his Windows client makes — that is why a body test that compares text widths can be trusted
here.

What is NOT in either is **texture data**: item icons render as the emulator's magenta "missing
texture" placeholder. A golden blessed on the player's Windows machine (real client on disk)
therefore differs here on every icon. Pixel-exact parity would need the client's CASC read through
`wowlua data pull --wow <install>` on the Windows box and its cache copied over — until then, treat
a Linux pixel diff as advisory, not as a regression (QM-220 owns the real data).

## A pixel assert this machine cannot judge is a SKIP, never a pass

`stage.sh` decides one machine fact and writes it into the staged tree as
`tests/machine.wowlua` (generated every run, never committed):

```lua
export const clientTextures = <true|false>
export const pixelReason = "no client texture data — pixel truth waits on QM-220"
```

It is `true` only when the path handed over in `WOWLUA_WOW_PATH` carries the client's **CASC** —
`<install>/Data` (a retail-family root) or `<install>/_forever_/Data` (a flavour-local one) — which
`tools/wowlua/textures.sh` answers and both runners ask. A directory *named* `Data/` is not enough:
the probe requires a non-empty `indices/*.idx` **and** a non-empty `data/data.*`, because an empty
or partial `Data/` would flip 12 visible skips into 12 hard failures on the placeholder. A
fonts-only tree (the gateway's `~/.wowlua/wowpath`) is `false`: **fonts are not textures**. `stage.sh`
prints the decision and the reason
(`stage: client textures = false (/home/pyrho/.wowlua/wowpath has no CASC index/archive pair …)`).
`BLESS=1` is refused by both runners when `textures.sh` says no, because `-u` would write goldens
with the magenta placeholder and DROP the ones it never compared.

Every test that calls `toMatchScreenshot` imports that module and parks itself behind `@skip`
with that reason where the answer is `false`:

```lua
import test, expect, config, skip from "wowlua:test"
import * as machine from "./machine"

@test("the rows are drawn right (golden)")
local function golden()
    expect(panel()).toMatchScreenshot("vendor two rows")
    expect(#mock.errors()).toBe(0)
end

if not machine.clientTextures then skip(machine.pixelReason)(golden) end
```

A skipped test prints as `- name (reason)` and the runners count it in `SKIPPED`, so the gateway
reads `PASS=31 FAIL=0 SKIPPED=12 compile_errors=0` — visible, and never a clean pass. A pixel
assert is NEVER silently skipped: on the game PC the same test runs and a stale golden fails
loudly (that is what `BLESS=1 bash tools/wowlua/run.sh` is for).

## A missing golden is a failed assert, never a free bless

wowlua's snapshot semantics create a golden that does not exist and report that test as **PASS**.
That is a silent bless: a renamed assert (or a retirement whose replacement changed the snapshot
label) reads green on a picture nobody has looked at. Both runners therefore snapshot the golden
set before and after the run and count every PNG the run invented as a **failed assert** unless
`BLESS=1` asked for it:

```
  NEW golden, written without BLESS=1: tests/__screenshots__/window.test.wowlua/…-stock.png
  -> wowlua passes a MISSING golden by creating it; counted as 6 FAILED assert(s). Bless on the game PC.
```

The lists are sorted and collated with `LC_ALL=C` — `comm` collates in the ambient locale and in
`en_US.UTF-8` it rejects a C-sorted list, which turns the comparison into "everything is new".

Keep the pixel assert in its own test. A test that also measures geometry keeps measuring it on
the gateway — splitting `toMatchScreenshot` out is what keeps both witnesses alive.

## Goldens

A golden is only blessed after a human (or a vision pass) has LOOKED at the PNG. Re-blessing is
its own commit, on the machine whose pixels are authoritative (the player's), and never a way to
turn a red run green. When a UI card retires or renames a panel element, the matching test is
re-aimed in the same card — the suite is not allowed to keep asserting a retired feature.

QM-221 re-aimed this corpus at 0.29.35: the tab bar is **ITEMS / STOCK / SETTINGS** (QM-176
retired GOLD, QM-177 added STOCK), the AH rows carry no trend strip / bars / market line
(QM-174) and the Orders page has no SUGGESTED block (QM-148). Those retirements are asserted, not
just deleted — `findButton(..., "GOLD") == nil`, `row.market == nil`, `Info().suggestCount == nil`.

Round 2 (2026-12-13) re-aimed it at **0.29.43** and made the lookups survive real fonts:

- the AUCTIONATOR button is found by the **head of `ShopList.Label()`**, not an exact painted
  string — QM-212 renamed the label to the LIST's name, and an exact compare died the moment the
  player's real fonts made the same button measure differently (his run: nil at `expect(btn)`);
- the Orders header is read as QM-233 draws it: one line, one label per column keyed by the CELL
  it names (`name/need/have/price/cap/total`), the row found by its `__ordersRow` marker, the ITEM
  label compared with the state DOT it sits over, the verb read off the verb BUTTON (`BuyText` is
  retired and asserted `nil`), and ACTIONS' box is the word's ink (centred on the X) rather than
  one X wide — one-button width wrapped the word at uiScale 0.64.

The PNGs in `tests/__screenshots__/` are blessed on the game PC (`BLESS=1 bash tools/wowlua/run.sh`)
and compared against the player's own client pixels; on the gateway they are `SKIPPED` (see above).
A UI card that changes a page ships with its corpus re-aim; a golden is only re-blessed on the
game PC, with the player's eyes on the PNG.
