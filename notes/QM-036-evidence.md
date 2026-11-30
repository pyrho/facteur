# QM-036 evidence — decision B (accent section headers) + square buttons

Scope: working tree only. **No deploy, no commit, no tag, no version bump** — `Quartermaster.toc`
and `ns.version` stay `0.24.0`.

## What changed

| file | change |
|---|---|
| `UI/Main.lua` (`HeaderAt`, ~:553) | the section header label is painted `C.accent` (was `C.textSection`, the `.41` white). Chip, count, caret, underline hairline, `OnClick` / `OnReceiveDrag` untouched. Comment records the accent-job rule. |
| `UI/Main.lua` (`OpenKeepPrompt`, `BuildMinPrompt`) | the four `UIPanelButtonTemplate` prompt buttons (**Keep / Automatic / Set / No minimum**) now go through `ns.Eui.Button(...)` like every other template button. They were the only four template buttons in the addon whose rounded `UI-Panel-Button-*` art was never handed to EUI's flat button skin. |
| `tools/harness/euitheme.lua` | block [2] re-pinned to decision B; block [7] added (square-button audit + static template handoff scan); instrumentation records `__tpl`, texture art path, nineslice margins and `SetColorTexture`; the fake facade records `S.Button` / `S.CloseButton`. |
| `tools/harness/mutate-qm036.py` | new: 7 mutants for this card (the card's three plus four more). |
| `tools/harness/mutate-qm035.py` | mutant `iv` re-pointed: it still asserted the old A rule (`its text colour is NOT the accent`). Now `section-header-back-to-plain` expects `[2] the section header label IS the accent`. (Stale mutation scripts rot silently — the skill says repoint them.) |

No radius constant was added, no field / toggle restyled, no layout, size, anchor or behaviour changed.

## [2] the two header checks (decision B, pinned both ways)

```
PASS  [2] the section header label IS the accent (decision B -- accent job 1)
PASS  [2] ...and NOT the white .41 section token (the plain A variant is gone)
PASS  [2] a body row is drawn (control for the negatives below)
PASS  [2] row labels are NOT the accent
PASS  [2] row secondary text (its reason line) is NOT the accent
PASS  [2] the section count beside the header is NOT the accent
PASS  [2] the row hint under the name is NOT the accent
PASS  [2] the header's underline is a hairline, not the accent
```

Two extra pins the rule needed:

```
PASS  [3] the section header followed the accent change (it is a bound token)
PASS  [7] every button reports radius 0 (no rounded art, no nineslice, no corner flag)
```

`[3]` matters: `C.accent === Skin.T.accent`, so `ns.PaintText(h.label, C.accent)` registers the label
as a theme-bound string — a live accent change in game repaints the header, it does not go stale at
build time. This is checked against a real accent change (blue → green) on an already-built window.

## [7] the button-radius enumeration (every button in the built window)

Radius is read as: no `rounded-*.tga` / `UI-Panel-Button-*` / `UI-DialogBox-*` art on any texture the
button owns, no `SetTextureSliceMargins` > 0, no `__qmRadius` / `__qmRound` corner flag; a
`UIPanelButtonTemplate` button must additionally have been handed to `S.Button` (EUI's
`WSkin.Button -> ApplyButton` fades the template art, then `SetColorTexture` + `AddBorder` — a flat
block, `EllesmereUIBlizzardSkin_WindowEngine.lua:483-524`); QM's own buttons must draw flat art
(WHITE8X8 or `SetColorTexture`).

```
INFO  button close radius=0 (WHITE8X8, 1 flat textures)
INFO  button button |cff4dd44dKEEP|r radius=0 (WHITE8X8, 11 flat textures)
INFO  button button |cffffd200MAIL|r radius=0 (WHITE8X8, 11 flat textures)
INFO  button button |cff6bd999AH|r radius=0 (WHITE8X8, 11 flat textures)
INFO  button button |cffa2a5a9VEND|r radius=0 (WHITE8X8, 11 flat textures)
INFO  button button |cff7a7d82LOOK|r radius=0 (WHITE8X8, 11 flat textures)
INFO  button bulk Keep radius=0 (WHITE8X8, 6 flat textures)
INFO  button bulk Mail to v radius=0 (WHITE8X8, 6 flat textures)
INFO  button bulk AH radius=0 (WHITE8X8, 6 flat textures)
INFO  button bulk Vendor radius=0 (WHITE8X8, 6 flat textures)
INFO  button bulk Look radius=0 (WHITE8X8, 6 flat textures)
INFO  button button Clear radius=0 (WHITE8X8, 6 flat textures)
INFO  button Fill mail (Fill mail) radius=0 (WHITE8X8, 6 flat textures)
INFO  button button Settings radius=0 (WHITE8X8, 6 flat textures)
INFO  button button Copy debug radius=0 (WHITE8X8, 6 flat textures)
INFO  button tab items radius=0 (WHITE8X8, 2 flat textures)
INFO  button tab settings radius=0 (WHITE8X8, 2 flat textures)
INFO  button tab gold radius=0 (WHITE8X8, 2 flat textures)
INFO  button button Graph radius=0 (template art faded by EUI's flat skin, 0 flat textures)
INFO  button button [plain] radius=0 (WHITE8X8, 1 flat textures)
INFO  button button Clear all radius=0 (template art faded by EUI's flat skin, 0 flat textures)
INFO  button button Clear classifications radius=0 (template art faded by EUI's flat skin, 0 flat textures)
INFO  button button Diagnostics radius=0 (template art faded by EUI's flat skin, 0 flat textures)
INFO  button button all radius=0 (WHITE8X8, 6 flat textures)
INFO  button button 30d radius=0 (WHITE8X8, 6 flat textures)
INFO  button button 7d radius=0 (WHITE8X8, 6 flat textures)
INFO  button section header Keep radius=0 (WHITE8X8, 11 flat textures)
INFO  button section header Vendor radius=0 (WHITE8X8, 11 flat textures)
INFO  button section header Look radius=0 (WHITE8X8, 11 flat textures)
PASS  [7] the audit found the window's buttons (control)
PASS  [7] ...of both kinds (QM's own / UIPanelButtonTemplate)
PASS  [7] ...including the controls the card names (close / Fill mail / tabs / bulk / settings / headers)
PASS  [7] every button reports radius 0 (no rounded art, no nineslice, no corner flag)
PASS  [7] static: every UIPanelButtonTemplate button is handed to the flat button skin
```

Coverage notes, stated plainly:
* `button [plain]` (1 flat) is a Settings autocomplete row — flat art, no label, so it is named by kind.
* The **Debug / Mail / Self-test** trio and the debug window's **Copy / Refresh** are built lazily
  (DebugMenu / Logic/Debug), so they are not in the built window. They are covered by the static
  check: 14 `CreateFrame("Button", …, "UIPanelButtonTemplate")` sites across the addon, every one
  followed by an `Eui.Button(...)` / `Skin("Button", …)` handoff (that scan is what caught the four
  prompt buttons above).
* The **vendor panel** rows are plain `Button`s over `Solid` fills (`UI/Vendor.lua:308`) — the same
  flat shape, and they are built on `MERCHANT_SHOW`, not by the window.
* The minimap button is round **by design** (a ring button) and is created at load, before the suite
  instruments `CreateFrame`; it is not one of the window's controls and is out of scope.
* Fallback honesty: with EUI absent, `UIPanelButtonTemplate` buttons keep Blizzard's stock art — the
  addon's documented no-EUI look. Every QM-drawn button is square either way. Making the fallback
  template buttons flat would be the restyle the card rules out; it is not in this change.

## Mutants (`python3 tools/harness/mutate-qm036.py`) — 7 of 7 CAUGHT

```
baseline euitheme.lua 86 PASS / 0 FAIL
i header-back-to-plain-A     CAUGHT 3 FAIL  named: FAIL  [2] the section header label IS the accent (decision B -- accent job 1)  :: 1.000,1.000,1.000,0.410 vs accent 1.00
ii accent-on-row-label       CAUGHT 2 FAIL  named: FAIL  [2] row labels are NOT the accent  :: 1.000,0.000,0.000,0.902
iii accent-on-section-count  CAUGHT 1 FAIL  named: FAIL  [2] the section count beside the header is NOT the accent  :: 1.000,0.000,0.000,0.902
iv corner-flag-on-fill       CAUGHT 1 FAIL  named: FAIL  [7] every button reports radius 0 (no rounded art, no nineslice, no corner flag)  :: Fill mail (Fill mail) :: corn
v rounded-art-on-fill        CAUGHT 1 FAIL  named: FAIL  [7] every button reports radius 0 (...)  :: Fill mail (Fill mail) :: roun
vi nineslice-on-fill         CAUGHT 1 FAIL  named: FAIL  [7] every button reports radius 0 (...)  :: Fill mail (Fill mail) :: nine
vii template-button-not-handed-over  CAUGHT 1 FAIL  named: FAIL  [7] static: every UIPanelButtonTemplate button is handed to the flat button skin  :: 14 sites, unskinned: UI/Main.lua:1084
```

(i)(ii)(iii) are the three the card names; (iv)(v)(vi) prove the three rounding mechanisms the guard
reads (flag / art / nineslice); (vii) re-creates the defect this card fixed and is caught by the
static scan alone — the runtime walk cannot see a lazily built prompt.

`python3 tools/harness/mutate-qm035.py` after the re-pin: **12 of 12 CAUGHT**.

## Gate

```
check.js         20 ok, 0 failed; highest upvalue 38 (UI\Main.lua; limit 60) — locals max 158/200
                 (measured identically on a copy with backups/QM-035/UI/Main.lua: 38 / 158 -> no growth)
compile51.sh     compiled ok=20 FAIL=0        (real Lua 5.1 via lupa)
toccheck.sh      OK  toc: 20 files listed, every one on disk, every .lua listed
mcp-lint.js      0 error(s), 0 warning(s), 5 note(s) across 812 lines
countall.sh      TOTAL ok=1864 fail=0        (24 suites + harness.lua; every suite 0 FAIL)
                 euitheme ok=86 fail=0
```

## Still the player's

In-game acceptance is unvalidated: reload, `/qm`, look at the section headers (accent) and the
keep / minimum prompt buttons (square). No paste-back needed beyond "headers are accent, prompts are
square" — reported to the PM, not self-certified here.
