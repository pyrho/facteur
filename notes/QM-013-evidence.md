# QM-013 evidence — the Polestar-Hairline visual pass (display only)

Shipped as **0.15.6**. Display only: no verdict, fill, mail or money path was touched.

## What the card asked for, and where it lives

| Card scope | Where | Notes |
|---|---|---|
| Skin tokens through `ns.Eui` | `UI/Skin.lua` (`ns.Skin.T`, 20 tokens) | Copied from **Polestar_Skins / Skins / Hairline** (v0.4.3.1, GPL) — the numbers, not the code. No Polestar code runs and no Polestar file is required: every surface is `Interface\Buttons\WHITE8X8`. |
| Header bar + title + version chip | `Main:Build` (`Skin.HeaderBar`, accent `headDiv`), `Main.BuildHeader` (`Skin.VersionChip`) | 37px band inside the 38px strip, 1px catch-light on top, accent rule under it, `v<ns.version>` chip left of the close button, never clickable so a band drag still moves the window. |
| Row striping + hover | `Render` -> `Skin.RowStripe(w, nRows)`; the rows' existing `HIGHLIGHT` texture on `C.hover` | Even drawn rows carry `#ffffff0a`; hover stays a 0.07 wash. |
| Verdict chips: pressed / selected | `MakeChip` -> `Skin.ChipPress`; filter chips -> `Skin.ChipActive` | Verdict colours are never touched: pressed = accent wash under the label on mouse-down, selected/muted = 1px accent box. |
| Section headers: accent underline + count badge | `HeaderAt` -> `Skin.HeaderPolish` | 1px accent rule, 14px pill behind the count; label, caret, chip and click handler stay QM-008's own. |
| `/gold` (QM-014 folded it into the settings page) | `UI/Settings.lua` `Build` / `RefreshGold` | The page now wears the same chrome: window ground + hairline outline, 38px title band, accent rule, footer band, version chip, accent underline under **WHO IS WHO** and **GOLD**, token column divider and hover washes, autocomplete popup on the panel token. Ledger rows keep their alternating band. The Blizzard dialog backdrop is the fallback only when `ns.Skin` is absent. |
| Lua 5.1 limits | `UI/Skin.lua` already registered in `Quartermaster.toc`; `ux3` already in `run.js`/`runall.sh` | No new addon file this round; nothing new to register. |
| Degrade without EllesmereUI | `ns.Eui` untouched | `ux3 [10]`: `PaintShell` is a no-op (no `EllesmereUI` global) and the skin is still drawn. |
| Syndicator hint stays readable | `row.hint` colour `C.textDim` = `#c2c5cc` | `ux3 [9]` pins: shown, text kept, every channel >= 0.7, sitting on a <= 0.06 band, verdict chip unchanged. |

Colour parsing note: `Skin.hex` reads Polestar's `#rrggbbaa` (alpha **last**). A parser that
reads alpha first silently turns every token translucent — `mutate-qm013.sh` has a mutant for
exactly that, and it is caught.

Forever 16001 has no texture gradients (`SetGradientAlpha` is not in the client), so
"gradient or accent line" ships as the accent line plus hairline bands. That is stated in the
header of `UI/Skin.lua`, not silently substituted.

## Files this round (0.15.6)

| file | change |
|---|---|
| `UI/Skin.lua` | + `Skin.Px`, `Skin.Ground`, `Skin.Popup`, `Skin.FooterBar`, `Skin.TitleRule` (round 1's tokens, `Border`, `HeaderBar`, `AccentRule`, `VersionChip`, `RowStripe`, `HeaderPolish`, `ChipPress`, `ChipActive` untouched) |
| `UI/Settings.lua` | settings-page chrome (above); Gold column's "nothing is sent" line lifted 10px so the footer band cannot cut it |
| `Core/Core.lua`, `Quartermaster.toc` | `0.15.5` -> `0.15.6` |
| `tools/harness/ux3.lua` | block **[13]**: the settings-page chrome — ground, band, accent rule, footer, version chip, both section underlines, 700x600, popup ground. 57 -> 67 checks |
| `tools/harness/mutate-qm013.sh` | now points at the live tree (round 1 pointed at a stale scratch copy) and carries 17 mutants, 6 of them against the settings chrome |
| `tools/qm013-preview.py` | renders `notes/QM-013-preview.png` from the tokens parsed out of `Skin.lua` |

Repo backups taken before editing: `backups/QM-013/{Skin,Settings,ux3}.*pre-chrome-1606`.

## Evidence run (this tree)

    check.js        15 ok, 0 failed; highest upvalues 34 (UI\Main.lua; limit 60, target 40)
    lua51compile    15 ok, 0 FAIL   (real Lua 5.1 via lupa)
    autocomplete   112 PASS, 0 FAIL
    debug          101 PASS, 0 FAIL
    mailmoney       63 PASS, 0 FAIL
    ux1            150 PASS, 0 FAIL
    ux2            148 PASS, 0 FAIL
    ux3             67 PASS, 0 FAIL   (was 57; [13] is the new settings-chrome block)
    splitstack      48 PASS, 0 FAIL
    syndicator      38 PASS, 0 FAIL
    qm014           27 PASS, 0 FAIL
    harness         50 PASS, 0 FAIL

`ux3` blocks: [1] the 20 tokens and their ranges, [2] title band + accent rule, [3] version chip,
[4] even-row banding only, [5] hover wash on every row, [6] chip press down/up with the verdict
colour untouched, [7] header underline + count pill, [8] mute-chip accent box, [9] the QM-012
hint, [10] no-EUI degrade, [11] gold ledger rows banded on the settings page, [12] a real chip
click still moving a verdict (display-only proof), [13] the settings page's chrome.

## Mutation run

`bash tools/harness/mutate-qm013.sh` — baseline PASS (67 checks), **17/17 CAUGHT**:

    m1  no row band at all            m10 accent becomes grey
    m2  band on every row             m11 mute chip has no box
    m3  band is a slab                m12 settings loses its ground
    m4  title band wrong ground       m13 settings loses its band
    m5  no version chip               m14 settings loses its footer
    m6  pressed wash never shows      m15 GOLD underline gone
    m7  no section underline          m16 WHO IS WHO underline gone
    m8  hint text unreadable          m17 popup is a bare frame
    m9  hex alpha read first

Round 1's "pressed wash always on" mutant was replaced: moving `press:Hide()` to `press:Show()`
at creation SURVIVES because `ChipPress`'s own `OnHide` re-hides the wash on the next re-render —
an equivalent mutant, not a hole. The replacement drops the `OnMouseDown` Show and is caught by
`[6] mouse-down shows it`.

## Client-API lint (hated-wow, flavor `forever`)

    Skin.lua      no issues found (325 lines, 156 calls checked)
    Settings.lua  0 errors, 0 warnings, 5 notes
                  notes = the five Quartermaster*-prefixed CreateFrame names (pre-existing)

## Deploy

`bash tools/harness/deploy-qm014.sh 0.15.6` — 16 files copied, 4 updated with a `.bak-0.15.6`
next to each: `UI/Skin.lua`, `UI/Settings.lua`, `Core/Core.lua`, `Quartermaster.toc`.
`diff -r -x '*.bak*' src/Quartermaster <install>` = exit 0; installed toc and `ns.version`
both `0.15.6`. Installed `UI/Skin.lua` is 324 lines, byte-identical to the tree.

## The preview image

`notes/QM-013-preview.png` is a **mock rendered from the token table by
`tools/qm013-preview.py`**, labelled as such on the image. It is not a client capture: fonts
and pixel snapping are only settled in game. It shows the palette, the band/rule/footer
structure, row banding + one hover row, the chips, and the settings page with both section
underlines.

## In game (user-run — the only thing owed)

1. `/reload`, then `/qm`: title band with `v0.15.6` at top right, hairline outline, accent rule
   under the band, alternating row bands, a hover wash on the row under the mouse, section
   headers with the blue underline and the count pill.
2. Click a verdict chip and hold: a faint blue press wash; the chip's own colour stays.
3. A mail row on a toon whose bank alt already stocks it: the `X has N [already stocked]` line
   is still readable on the band.
4. `/gold` (or `/qms`, or the Settings button): same black glass, band, version chip, WHO IS WHO
   and GOLD both underlined, both keep boxes, the ledger banded, the autocomplete list in the
   same palette.
5. The settings page is 700x600 and still tight only at very low resolution (QM-014's caveat,
   unchanged).

## Caveats

- The autocomplete popup is now opaque (the panel token at full alpha); it used to be the
  tooltip backdrop at 0.92. Better over the page, fully solid over the game world.
- `Skin.Ground` replaces the dialog backdrop on the settings page; there is no `SetBackdrop`
  left there, so a future edit must draw a ground or the window will be see-through.
- The mock's item names and purses are sample data; only the tokens are read from the addon.
