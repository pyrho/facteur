# QM-022 — the diagnostics menu (Dump / Mail / Self-test as buttons)

Card: `t_e57bd68c` (DB board `quartermaster`). Note: `kanban/cards/QM-022.md` in this repo is the
EARLIER, superseded floor card (`t_f60259cd`) — same number, different card. This note is the
diagnostics menu and nothing else.

## What shipped (working tree, nothing deployed, no version bump)

| file | hunk |
|---|---|
| `src/Quartermaster/UI/DebugMenu.lua` | NEW. `ns.DebugMenu.Popup(anchor)` builds/hangs/shows the popup, `:Toggle(anchor)` is the settings button's handler, `Info()` exposes display state. Own frames, no Main.lua hunk. |
| `src/Quartermaster/UI/Settings.lua` | ONE hunk: a `Diagnostics` button in the footer at `BOTTOMRIGHT -178 68` whose OnClick probes `ns.DebugMenu` at CLICK time (the module loads after this file) and says so in chat when it is missing. Nothing is touched at load. |
| `src/Quartermaster/Quartermaster.toc` | `UI\DebugMenu.lua` after `UI\Settings.lua`. |
| `tools/harness/run.js` | same file added to the load list. |
| `tools/harness/runall.sh`, `countall.sh` | `qm022` in the suite loop. |
| `tools/harness/qm022.lua` | NEW suite, 50 checks, 7 blocks. |
| `tools/harness/mutate-qm022.py` | NEW mutation sweep, 12 mutants. |

No edit to `Logic/Debug.lua` (`DebugMenu` calls `ns.Debug.Build()` — the dump is not re-implemented)
and none to `UI/Main.lua` (`Self-test` drives the real `/qm test` runner through the `/qm` handler).

## How it works

- **Dump** / **Mail**: `ns.Debug.Build()` / `ns.Debug.Build("mail")` under `ns.Silent`, split into
  lines, rendered in a read-only multi-line EditBox inside a `UIPanelScrollFrameTemplate`, and the
  SAME text goes to `CopyToClipboard` from the button's own OnClick (the restricted call's hardware
  event). Plain `Dump` carries no mail block; `Mail` appends `--- mail: last Fill() attempt ---`.
- **Self-test**: swaps `ns.Print` for the duration, calls `SlashCmdList.QUARTERMASTER("test")` under
  `ns.Silent`, strips the `|cAARRGGBB`/`|r` escapes, puts `ns.Print` back (even when the run throws),
  and restores a `/qm` window the player already had up (the runner hides it unconditionally).
- Popup: 260x340, `FULLSCREEN_DIALOG` (the copy window's strata — a DIALOG frame can be buried under
  the settings page, which the suites cannot see), `Skin.Ground/HeaderBar/AccentRule/FooterBar`,
  movable + clamped to screen, anchored `BOTTOMLEFT` to the button's `TOPLEFT` (+6) and centred when
  the button has no rect yet. `ns.EscClose("QuartermasterDebugMenu")` is called at BUILD time, so the
  ESC list is untouched at load (the 0.19.5 "no popup in UISpecialFrames" rule is about the main
  window's popups; this one is its own window, as the card requires).
- Read-only: every read is inside `ns.Silent`; nothing rescans, nothing is written to a surface it
  reads. `CopyToClipboard` is never called on show/refresh — only from a click.

## Evidence (run against a frozen snapshot taken 2026-11-30 12:02)

`scratch/qm022/snap1` = `src/Quartermaster` copied at 12:02 (md5 of `UI/DebugMenu.lua`
`bb01714ce3fae7439dae154d8709fea6`), because the live sibling `t_b8ce2ace` was writing
`Logic/Judge.lua`, `Logic/Debug.lua` and `UI/Vendor.lua` at that moment and a gate run at 11:59 read
42 FAILs in judge-dependent suites from a half-written Judge.lua (none in qm022).

    bash tools/harness/countall.sh <snap>    -> 20 suites, TOTAL ok=1382 fail=0   (qm022 ok=50 fail=0)
    bash tools/harness/toccheck.sh <snap>    -> OK toc: 18 files listed, every one on disk, every .lua listed
    bash tools/harness/compile51.sh <snap>   -> compiled ok=18 FAIL=0        (real Lua 5.1 via lupa)
    node check.js <snap>                     -> 18 ok, 0 failed; highest upvalue count 38 (UI\Main.lua)
                                                UI\DebugMenu.lua (upvalues max=14/60, locals max=26/200)
    node tools/mcp-lint.js                   -> 18 files; DebugMenu.lua 0 error / 0 warning / 3 info
                                                (the same global-frame-name notes Debug.lua carries)

Suite blocks (`node run.js <addonDir> harness.lua qm022.lua`): 50 PASS / 0 FAIL

    [1] settings button is the entry point -- present, in the footer, opens on its own OnClick,
        toggles shut/open, popup anchored BOTTOMLEFT to that button, and an unlaid-out anchor
        centres instead. Nothing is built before the first press.
    [2] popup shape -- 260 wide, Dump/Mail/Self-test + Copy, read-only multiline box in a scroll
        frame, instructions instead of a blank box, in UISpecialFrames (and NOTHING of it in that
        list before the press; the main window's popups stay unregistered).
    [3] Dump -- the box text is BYTE-EQUAL to ns.Debug.Build()'s text (1897 chars), same first line,
        the section labels /qm debug prints, real verdict rows, and that same text copied.
    [4] Mail -- byte-equal to ns.Debug.Build("mail") (2079 chars) and the plain dump has no mail block.
    [5] Self-test -- the runner's own stage names (core loaded / bag scan runs / settings window builds)
        as PASS lines, colour codes stripped, the runner's tally line, ns.Print restored, a /qm window
        the player had up is left up, Copy hands the self-test list over.
    [6] Read-only -- opening copies nothing; Dump and Mail rescan the bags 0 times and move neither
        ns.CallStats counter; exactly the two click-driven copies happened.
    [7] Independent -- opens and dumps with the /qm window hidden, does not show it, settings page
        unaffected, no vendor panel built.

Mutation sweep (`python3 tools/harness/mutate-qm022.py`): baseline 50 PASS / 0 FAIL, **12 of 12 CAUGHT**,
each with a real `FAIL` line:

    A1 render-null              11 FAIL   box no longer shows the dump
    A2 dump-uses-mail            3 FAIL   plain Dump becomes the mail variant (2079 vs 1897 chars)
    A3 no-esc                    1 FAIL   ESC membership missing
    A4 copy-on-show              2 FAIL   clipboard touched on show, not on click
    A5 print-not-restored        1 FAIL   capture left behind
    A6 lines-drop-tail           3 FAIL   last line cut (1885 vs 1897 chars)
    A7 never-anchored            1 FAIL   popup ignores its button (CENTER/CENTER)
    A8 toggle-always-hides       2 FAIL   button can never reopen it
    A9 settings-old-window       1 FAIL   Diagnostics opens the old copy window instead
    A10 copy-copies-nothing      1 FAIL   Copy hands an empty string
    A11 mail-is-plain            2 FAIL   Mail renders the plain dump
    A12 no-window-restore        1 FAIL   Self-test leaves the /qm window hidden

## In-game acceptance (the user's; still pending)

1. `/qms` -> bottom row of the settings page -> **Diagnostics**.
2. The popup opens above that button. **Dump** fills the list and copies; paste it back
   (it must start with `=== Quartermaster 0.20.0 debug ===` and carry one `label :` line per section).
3. **Mail** adds the `--- mail: last Fill() attempt ---` block.
4. **Self-test** lists `PASS ...` lines and a `--- N passed, 0 failed ---` line; **Copy** copies it.
5. Esc closes the popup (and the settings page behind it — one Esc closes both).

## Deploy notes for the PM

- Deploy the whole tree (`toc` gained a line: a listed-but-missing file kills the addon at load).
- `toccheck.sh` + `countall.sh` against the install after the copy.
- Sibling overlap at the time of writing: `UI/Settings.lua` also carries `t_b8ce2ace`'s
  `C_Item.GetItemInfo` hunk at line 482 — leave both hunks.
