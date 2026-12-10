#!/usr/bin/env python3
"""mutate-qm030.py -- RETIRED by QM-205 (2026-12-11). NOT in mutations.sh.

QM-030 proved "one control, one glyph": every close button carries ONE "X" (no
template glyph, no SetText on the button, the EllesmereUI skin's own glyph
REPLACES ours instead of stacking) and the fold caret is two rotated hairlines
with no third mark. Five mutants, all aimed at ux4.lua block [12].

QM-199 (fa39480) rewrote ux4.lua wholesale for the floor retirement: 2144 -> 535
lines (1747 deleted) and block [12] went with the rest. All five mutants still
APPLY (the code they patch is untouched and still ships) and all five ran
against 22 green checks -- the suite simply no longer measures the surface, so
"applied + passed" was a SURVIVOR on every one.

  A  template-glyph-region    -> Core/Core.lua's close helper gains a second
                                 glyph region (the template / EUI texture)
  B  settext-x-on-button      -> btn:SetText("X") next to the real glyph
  C  dart-back                -> Skin.Caret grows the old third mark in the apex
  D  one-arm-not-turned       -> one caret hairline is never rotated 45 degrees
  E  skin-glyph-stacks        -> UI/Eui.lua stops handing the CloseButton to the
                                 skin, so our X stays visible under theirs

The BEHAVIOUR is not retired -- it ships and the player sees it every time the
window opens. This is a pure COVERAGE LOSS: the checks died with the suite they
lived in, and nothing measures the close glyph or the caret today.

A follow-up card restores a small block in the CURRENT ux4 (it already has
`openWindow`, `plantEui`, `walk`/`kids` and `text`) with the three helpers the
old block used (`closeOf`, `glyphs`, `checkClose`: count FontStrings whose text
is "X" on the button, require zero glyph textures, require the button itself
carries no text) plus the caret probe (`#kids - before == 2`, both arms at
pi/4, `c.dart == nil`). Those five mutants then come back unchanged.
"""
import sys

print("mutate-qm030.py: RETIRED by QM-205 -- QM-199 (fa39480) deleted ux4 block "
      "[12]; the one-glyph/caret behaviour still ships but is unguarded now. "
      "See the header for the restore recipe.")
sys.exit(0)
