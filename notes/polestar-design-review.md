# Polestar — design review, and the EllesmereUI design language

Read-only review. Two sources only: the installed addons' own source (client-extracted, this
machine) and the screenshot of Polestar's settings page (visual, pixel-estimated where it says so).
QA on Forever, interface 16001.

---

## 1. What the design is

A **flat, warm-black, single-accent utility shell**. Near-black nav rail on the left, charcoal
content column on the right, one accent colour that never exceeds a few percent of the surface,
depth from value ramps and 1px alpha borders — not from gradients, shadows or bevels.

Two things are being looked at at once, and they are separable:

| Layer | Owner | What it decides |
|---|---|---|
| **Theme** (palette, font) | **EllesmereUI** | accent, panel colour, font face, re-theme events |
| **Structure** (layout, controls, hierarchy) | **Polestar** | two-column shell, nav rail, tabs, settings table, tags |
| **Looks** (10 named presets) | **Polestar_Skins** | Atlas, Aurora, Beacon, Hairline, Lanterns, Lumen, Sheen, Umbra, Vellum, Waymark |

That separation is the finding. Copy the structure and subscribe to the theme; never copy colour
literals into a new addon.

---

## 2. The theme is a contract, not a stylesheet

`EllesmereUI.RegisterSkin(name, applyFn)` (`EllesmereUI_SharedHelpers.lua:67`) hands the addon a
`primitives` table `S` with **four** readers:

| Reader | Returns | Polestar does |
|---|---|---|
| `S.GetAccentColor()` | r, g, b | selection bar, on-states, primary button, status dots |
| `S.GetPanelColor()` | r, g, b, a | the shell's panel surface |
| `S.GetFont()` | path, flag | every fontstring, size kept per role (Polestar's own scale) |
| `S.OnLooksChanged(cb)` | — | registers `Theme.Refresh`, so a re-theme repaints live |

Polestar's whole bridge is nine lines (`Theme/Theme.lua:3359-3367`):

```lua
local function onSkin(primitives)
    S = primitives
    if S.OnLooksChanged then pcall(S.OnLooksChanged, function() Theme.Refresh() end) end
    Theme.Refresh()
end
if EllesmereUI and EllesmereUI.RegisterSkin then
    provider = "EllesmereUI"
    pcall(EllesmereUI.RegisterSkin, ADDON, onSkin)
end
```

Defensive on purpose, and worth copying exactly:

- every reader is called through `pcall` and type-checked (`if ok and type(r) == "number"`), so an
  unknown/older EUI build **degrades to Polestar's own Dusk scheme** instead of erroring;
- **ErgoBars** exposes the same contract (`ErgoBarsLooks.RegisterSkin`), and EUI wins when both are
  loaded — this pattern is a de-facto standard on this client, not an EUI quirk;
- `UI_SCALE_CHANGED` / `DISPLAY_SIZE_CHANGED` re-run `Theme.Refresh` so 1px borders stay crisp;
- a `batch(fn)` wrapper repaints **once** after a group of settings, never once per setting.

---

## 3. Extracted tokens

All values below are **client-extracted** from `EllesmereUI/EllesmereUI.lua` unless marked
*(screenshot estimate)*. The `STYLE` block (`:165-232`) is the single visual settings file — its own
comment calls the values "edit these to adjust the look".

### 3.1 Surface ramp — one warm tint at successive lightnesses

EUI's comment: *"The dark surfaces below (and the options' popups) share one faint warm tint, that of
`#100d0a`, each at its own lightness."* That warm cast is why it doesn't read as default gray.

| Token | r,g,b | ≈ hex | Use |
|---|---|---|---|
| `BG_R/G/B` | 0.067, 0.067, 0.067 | `#111111` | app background |
| `PANEL_BG` | 0.069, 0.058, 0.047 | `#120F0C` | panel surface |
| `BTN_BG` @ 0.6 | 0.089, 0.080, 0.072 | `#171412` | button fill |
| `DD_BG` @ 0.9 | 0.103, 0.095, 0.088 | `#1A1816` | dropdown fill |
| `CB_BOX` | 0.112, 0.105, 0.098 | `#1D1B19` | checkbox box |
| `TG_OFF` @ 0.65 | 0.267, 0.267, 0.267 | `#444444` | toggle track, off |
| Row stripe | black @ 0.1 / 0.2 | — | odd/even overlay |
| `SL_INPUT` @ 0.25 | 0.030, 0.023, 0.018 | darkest | slider input box |

### 3.2 Borders — white with alpha, never a grey colour

| Token | Alpha | Use |
|---|---|---|
| `BORDER_A` | **0.05** | global frame/panel border |
| `CB_BRD_A` / `CB_ACT_BRD_A` | 0.05 → 0.15 | checkbox, unchecked → checked |
| `SL_INPUT_BRD_A` | 0.12 | slider input outline |
| `DD_BRD_A` / `DD_BRD_HA` | 0.20 → 0.30 | dropdown, idle → hover |
| `BTN_BRD_A` / `BTN_BRD_HA` | 0.30 → 0.45 | button, idle → hover |

One hue, one channel: **white, alpha only.** That is what makes every border work on any background
tint without a second palette.

### 3.3 Text ramp — also white + alpha, five steps

| Token | Alpha | Use |
|---|---|---|
| `TEXT_WHITE` | **1.00** | primary label, selected nav |
| — | 0.70 | button text, hover |
| — | 0.53 (`TEXT_DIM_A`) | secondary label, first line under a heading |
| — | 0.50 | dropdown value |
| — | 0.41 (`TEXT_SECTION_A`) | section header, category tag |
| — | 0.11 | disabled nav text |

### 3.4 Accent

| | Value | Note |
|---|---|---|
| Canonical default | `#0CD29D` | "teal", EUI's own comment |
| **Forever client default** | `#DCA77F` | soft bronze — `EUI_CLIENT_FOREVER == true` branch, `EllesmereUI.lua:30-33` |
| Chosen accent | always wins | your screenshot is the teal, i.e. a chosen accent |

Accent is a **state and action colour only**: selected nav bar, active tab icon, toggles on, primary
button, "Click to point the arrow here", progress/status dots. It is never a background fill and
never body text.

Toggle spec: off = `#444` @0.65 track + white knob @0.5; on = accent @0.75 track + white knob @1.0.
So **state is carried by knob position and fill together** — colour is not the only cue.

### 3.5 Geometry and type

| Element | Spec | Source |
|---|---|---|
| Frame, nav rail, nav rows, tabs, settings panel | **square**, 0 radius | screenshot + Polestar structure |
| Fields (search, dropdown), tooltip | slightly rounded, ~4-6px | screenshot estimate |
| Toggles, BETA badge | pill | screenshot |
| Rounding mechanism | EUI ships `rounded-1.tga … rounded-16.tga`, `MAX_RADIUS = 16`, capped per frame | `EllesmereUI_RoundedCorners.lua:77/505` |
| Sidebar width | ~280px, ~18% of the shell | screenshot estimate |
| Settings row height | ~30px, no row dividers (spacing carries the rhythm) | screenshot estimate |
| Type scale | 11 tag · 13 label · 14 nav/tab · 16-18 heading · logo uppercase + letter-spaced | screenshot estimate, ±1px |
| Font | `EllesmereUI.EXPRESSWAY` (EUI Highway), per-module override via `EllesmereUI.GetFontPath("<module>")` | `EllesmereUI.lua:377/1051` |
| Icons | small line icons, monochrome, accent only when active | screenshot |

EUI deliberately owns **no font sizes** — it hands out a face and Polestar keeps its own scale.
That is the right split for QM too.

---

## 4. Structure worth stealing (independent of theme)

1. **Two-column shell**: near-black rail + charcoal content. Selection = a **3px accent bar flush to
   the left edge** + one step lighter row + white text. No pill, no border, no icon recolour needed.
2. **Rail footer as a status strip**: version, `BETA` pill, social icon, profile switcher. Cheap
   information, always in the same place.
3. **Header = breadcrumb + one-line purpose sentence** ("The guide window, the arrow and its routes,
   and what Polestar does for you."). Every page says what it is for, once.
4. **Search that talks like a person**: *"Ask or search: how do I hide the arrow?"* — this is the
   single best idea on the page, and the most expensive to copy well.
5. **Flat tab row, icon + word, active = white text + accent icon.** No filled pill: on a dark panel
   a filled pill competes with the accent the selection bar already owns.
6. **Settings rows**: `label` (13px, white) + `category tag` under it (11px, 0.41) + control
   right-aligned in a value column. Tags under labels are what make a 200-setting page scannable
   without a second column.
7. **Progressive disclosure**: "Most used" first, `Changed 21` filter, `Pinned` section with a
   one-line explanation of how to pin.
8. **One accent per screen region.** The rail's bar, the active tab's icon, the on-toggles — each
   sits in a different region, so the eye never gets two competing "you are here" signals.

---

## 5. Critique — where it works and where it drifts

**Works**
- Accent surface area is ~5%; that is why a neon green reads as a tool instead of a toy.
- Text by alpha, not by grey, keeps one hue across every surface lightness.
- Controls aligned in a value column, labels left — the page is skimmable at a glance.
- The contract means the addon inherits EUI forever, including a user's accent change, for free.
- Toggle state has two cues (fill + knob position), so it survives colour-blindness and a low-alpha
  accent.

**Drifts**
- **11px @ 0.41 alpha** for the category tags is the weakest contrast on the page; on a warm-black
  panel (#120F0C) that is a ~2.4:1 pair — legible on a good monitor, mush on a laptop in daylight.
  If a second line of information matters, it needs ≥0.53.
- **One accent, three meanings**: "you are here" (nav bar), "this is on" (toggle), "do this"
  (primary button). It holds only because they occupy separate regions; adding a fourth use (e.g. a
  row of accent-valued numbers) would break it.
- **Three radii on one page**: 0 (shell/rows), ~4-6 (fields), pill (toggles/badges). That is a
  defensible scale but it needs to be a rule — the moment a fourth radius appears the language looks
  accidental.
- **Dead space**: the tall window keeps ~40% empty under "Most used" when the content is short. The
  shell is fixed-height, so short pages look unfinished rather than calm.
- BETA pill uses yellow, a second hue, in the same footer as the accent and the blue Discord icon.
  Three hues in 40px — small, but it is the one place the discipline slips.

---

## 6. What this means for Quartermaster

QM today: own palette in `UI/Skin.lua`, its own font accessor (`Skin.Font` since 0.24.0), a square
frame, and — since 0.23.0 — a tab bar. It is already the right *structure*; it is the wrong *source*
of colour.

Concrete, card-sized list:

1. **Subscribe instead of hardcode.** Call `EllesmereUI.RegisterSkin("Quartermaster", onSkin)` and
   take `GetAccentColor` / `GetPanelColor` / `GetFont` / `OnLooksChanged`. QM already re-fonts on the
   skin callback; extend that path to accent + panel and the whole theme follows a user's accent
   change live.
2. **Adopt the ramps.** Text 1.0 / 0.70 / 0.53 / 0.41 white-alpha; borders white 0.05 global and
   0.30 on controls; row striping black 0.1/0.2 rather than two fills.
3. **Accent usage rule, written down**: selection bar, on-states, primary action. Nothing else.
   **Player decision (30 Nov): B — section headers keep the accent too.** Taken after seeing the A/B
   mockup with the review's "fourth use" warning on the table. It buys section scanning on a long
   page at the cost of one more meaning; the rule that remains is: section headers + selection bar +
   on-states + primary action, and **nothing else** — no accent on row labels, counts, values or
   body text.
4. **Map the tab bar to the rail language**: 3px accent bar flush left on the active tab, one step
   lighter row, white label, count right-aligned — instead of a filled pill.
5. **Keep square**: frame, rows, tabs, **and buttons** at 0 radius; fields ~6; toggles pill. Three, no more.
6. **Do not copy Polestar's 11px/0.41 tag.** QM's row hints (floor, "no bank alt set", AH value) are
   carrying real decisions — they belong at 0.53, not 0.41.

---

## 7. Provenance

- **Client-extracted**: every token in §3 (`EllesmereUI.lua` `STYLE` block, accent branch,
  `EXPRESSWAY`), the skin contract (§2, `EllesmereUI_SharedHelpers.lua:67`,
  `Polestar/Theme/Theme.lua:3359-3367`, `:471-483`, `:1670-1672`), the radius mechanism
  (`EllesmereUI_RoundedCorners.lua`), the looks list (`Polestar_Skins/Skins/`).
- **Player-visible/screenshot**: all pixel sizes in §3.5 and §4 (sidebar 280px, rows 30px, type
  scale) — estimates from one 1920-wide screenshot, ±1-2px; not client data.
- **Not verified**: Polestar's exact font sizes per role (its `SetFont` calls resolve through a
  role table rather than literals, so a grep does not yield them); the 10 named Looks were listed,
  not opened.
