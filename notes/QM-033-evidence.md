# QM-033 evidence — QM's text in EllesmereUI's face

Card: `kanban/cards/QM-033.md` · DB task `t_90fad78c` · tree only: **not deployed, not committed, not
tagged, no version bump** (`Quartermaster.toc` / `ns.version` stay 0.23.0).

Install state at the time of this card: `_forever_\...\AddOns\Quartermaster` is at **0.23.0** (the PM
deployed QM-032), so `diff -rq -x "*.bak*"` tree-vs-install shows exactly this card's 10 addon files and
zero `Only in` lines. Nothing was copied to the install from here.

## What changed

| File | Change |
|---|---|
| `UI/Skin.lua` | `Skin.FontPath(refresh)` (resolve + cache), `Skin.Font(fs, size, flags)` (re-font one string), `Skin.RefreshFonts()` (re-read the face, re-apply to every string QM owns). |
| `Core/Core.lua` | `ns.FontString(parent, name, layer, template, size, flags)` — the one creation path for every fontstring. |
| `UI/Eui.lua` | `Replay()` (the EUI skin callback) and `PaintShell` call the skin's font refresh after the skin lands. |
| `UI/Main.lua`, `UI/Settings.lua`, `UI/Vendor.lua`, `UI/GoldGraph.lua`, `UI/DebugMenu.lua`, `UI/Tabs.lua`, `UI/Skin.lua`, `Logic/Debug.lua` | 68 `X:CreateFontString(a, b, c)` sites become `ns.FontString(X, a, b, c)`. Nothing else in those hunks: no size, colour, anchor or text change. |
| `tools/harness/harness.lua` | The template font model (`FONT_TEMPLATES` from Blizzard's `FontStyles.xml`/`Fonts.xml`) plus real `SetFont`/`GetFont` on the stub's fontstrings. |
| `tools/harness/font.lua` (new) | 27 checks, blocks [1]-[6]. |
| `tools/harness/mutate-qm033.py` (new) | 6 mutants. |
| `tools/harness/runall.sh`, `tools/harness/countall.sh` | `font` added to the suite loop. |

## Where the face comes from (provenance)

- **Installed addon source (read-only), i.e. addon truth**: `EllesmereUI.EXPRESSWAY` at
  `EllesmereUI.lua:1051` and `:2607` (`LOCALE_FONT_FALLBACK or MEDIA_PATH.."fonts\\EUI Highway.ttf"`);
  `EllesmereUI.GetFontPath(addonKey)` at `EllesmereUI_Fonts.lua:410` — it returns the per-module override
  when one is set, else the global font, and nil only when the font DB is not up yet.
- **Blizzard-published client source** (`FontStyles.xml` / `Fonts.xml`, shipped with 16001): the templates
  QM uses resolve to `Fonts\FRIZQT__.TTF` at 10 (`GameFontNormalSmall`), 12 (`GameFontNormal`,
  `GameFontHighlight`) and 16 (`GameFontHighlightLarge`).
- **Client API check** (`wow_api_diff`, flavor forever): `SetFont` documented; `GetFont` /
  `GetShadowColor` / `GetShadowOffset` documented (Blizzard's own shipped code reads them —
  `Blizzard_ChatFrameBase/FloatingChatFrame.lua:647`). Note `wow_api_diff` reports `FontString:SetFont`
  as NOT AVAILABLE under that dotted spelling — the bare name is the documented one.

## Design calls, and why

- **The factory lives in `Core`, not in `Skin`.** The card asked for `Skin.Text` for new strings, but the
  `tabs` suite ([10]) pins that the window still builds with `UI/Skin.lua` out of the picture;
  `ns.FontString` reads `ns.Skin` at call time and degrades to a plain template fontstring. Same
  precedent as `ns.CloseButton`, which lives in Core for exactly that reason.
- **Family only.** Size and flags are read back with `fs:GetFont()` and passed through unless the caller
  names its own, so the 10/12/16 spread survives. Colour is never touched. Every size in use exists in a
  TTF face, so nothing needed adjusting.
- **Shadow carried across the swap.** `Skin.Font` reads `GetShadowColor`/`GetShadowOffset` before
  `SetFont` and re-applies them after, because a face change can drop the template's shadow and QM's text
  sits on a near-black ground. Both getters are on 16001; the path is `pcall`'d and nil-degrading.
- **The three `EditBox`es are deliberately untouched**: they use `SetFontObject(ChatFontNormal)`, and
  EllesmereUI swaps that object's face itself (`EllesmereUI_Fonts.lua:1108`). Re-fonting them would be a
  second, competing source of truth.
- **`UI/Minimap.lua`'s tooltip lines need nothing from QM**: EUI swaps the shared `GameTooltipText`,
  `GameTooltipHeaderText` and `GameTooltipTextSmall` objects (`EllesmereUI_Fonts.lua:1128-1130`), so the
  minimap hint already follows the UI font. The card listed them; the honest answer is "already covered by
  EUI, not by a QM tooltip hack".
- **No EUI = no change at all.** `Skin.FontPath()` returns nil, `Skin.Font` returns before any write, and
  the fontstring keeps the Blizzard template face — pinned by `font.lua` [3].

## Gate

- `countall.sh` (own prefix `scratch/qm033-gate2.txt`): 24 suites, **TOTAL ok=1769 fail=0**
  (QM-032 baseline 1742 + 27 `font`).
- `check.js`: 20 files ok, **upvalue max 38 (`UI/Main.lua`, unchanged; limit 60, target 40)**,
  `UI/Skin.lua` 6, `Core/Core.lua` 5.
- Real Lua 5.1 compile (`compile51.sh`): **20 ok / 0 FAIL**. `toccheck.sh`: 20 listed, all on disk.
- Lint (`mcp-lint.js`, rewrote `notes/lint-forever.txt`): **0 error / 0 warning / 5 notes** on 20 files.
- Mutants (`mutate-qm033.py`): **6 of 6 CAUGHT**, each by a named FAIL —
  (i) helper no-ops → `[1] every fontstring carries EllesmereUI's EXPRESSWAY face` (92/92 wrong);
  (ii) size dropped (`SetFont(path, 12, …)`) → `[1] …each at the size its Blizzard template gave it`
  (spread collapses from `10x81 12x10 16x1` to `12x92`);
  (iii) the per-module key never asked → `[2] GetFontPath('quartermaster') beats EXPRESSWAY`;
  (iv) the replay stops re-fonting → `[4] a later EUI skin callback re-applies the moved face`;
  (v) a surface creates its own fontstring (`Vendor.lua`) → `[5] no shipped file creates a fontstring
  outside ns.FontString`;
  (vi) the factory creates without fonting → `[1]` again.

## font.lua, block by block

1. EUI with `EXPRESSWAY` only: 92 fontstrings, every one on that path, every size its template's
   (`10x81 12x10 16x1`), no unreadable string, and `Skin.FontPath()` returns the face.
2. `GetFontPath("quartermaster")` set to a different path than `EXPRESSWAY`: all 92 strings take the
   override, and the key asked for is `"quartermaster"`.
3. No `EllesmereUI`: all 92 keep `Fonts\FRIZQT__.TTF` at their template sizes; `Skin.FontPath()` is nil.
4. EUI registers after load, then the player moves the font (`EXPRESSWAY` changes) and the skin callback
   fires: every string takes the new face, no size moves, `Skin.RefreshFonts()` re-fonts 92 strings.
5. Static, over the shipped source the suite is handed: no file creates a fontstring outside
   `ns.FontString` (the factory's own line in `Core/Core.lua` is the one exemption) and the factory is
   used at >= 68 sites — this is what covers the surfaces the suite never builds (vendor panel, dump
   window, close buttons).
6. SETTINGS and GOLD pages built through their tabs: each page's own strings are on the face at their
   sizes, and the whole tree still audits clean afterwards.

## Not verified offline

- **How it renders in the client.** The stub records the face and size only; the visual match (glyph
  shapes, kerning, whether EUI's Expressway at 10px reads the same as FRIZQT at 10px) is the player's
  in-game glance. Expect the text to be slightly narrower — that is the face, not a size change.
- **The shadow carry-over.** The stub does not model template shadows, so that `pcall` path is defensive
  and unproven offline; in game it is "does the text still have a soft shadow".
- **EUI's per-module override actually existing for `"quartermaster"`.** `GetFontPath` answers the global
  font when no override is stored, which is the normal case; the suite plants both shapes.

## Next card

`QM-034` (`t_3c085ba2`) edits `UI/Main.lua` + `UI/Settings.lua` for the quest toggle. Anything it adds
must create fontstrings through `ns.FontString` — `font.lua` [5] fails on a raw `:CreateFontString`.
