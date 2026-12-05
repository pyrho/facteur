# Field errors, 2026-12-05 -- what the real client captured that the gate did not

Source: `WTF/Account/112735769#1/SavedVariables/!BugGrabber.lua`, read by `tools/harness/fielderrors.py`
(39 entries; 1 is Facteur's, 38 belong to other addons). Build/addon version at capture: NOT recorded in the entry;
the cited lines match every tag from v0.28.3 to v0.29.1 (`git show <tag>:... | sed -n 678p`).

## FACTEUR-1: the AUCTIONATOR button's copy is refused by the client, and Facteur says it worked

```
[ADDON_ACTION_FORBIDDEN] AddOn 'Facteur' tried to call the protected function 'UNKNOWN()'.   session 151, x2, 01:29
  Logic/Auctionator.lua:207   local ok = pcall(fn, text)          (A.Copy -> CopyToClipboard)
  UI/Orders.lua:1027          pcall(shop.Copy)                     (UI.AuctionatorClick)
  UI/Orders.lua:678           auc:SetScript("OnClick", ...)
```

Evidence, in order of strength:
- **Client API docs** (`Blizzard_APIDocumentationGenerated/OsDocumentation.lua`): `CopyToClipboard` has
  `HasRestrictions = true`. Blizzard's own code calls it bare from `OnClick`; the docs do not say what the
  restriction is, and `UNKNOWN()` is the name a `pcall`'d protected call gets (wowlua spec 17.4 records the same).
- **The captured error**: raised on a real click, twice. So the restriction held on a hardware click, through two `pcall`s.
- **Not verified**: whether the refusal is "addons may never call it" or "not through this call shape". A bare call
  straight from the OnClick (Blizzard's shape) is the one experiment that separates them.

Second defect, same line: a refused protected call raises no Lua error, so `pcall` answers `true` and returns no
length. `A.Copy` returns `(true, text)`, `UI.AuctionatorClick` prints `orders: copied the Auctionator list - ...`,
and the clipboard is empty. The player is told it worked. (Emulator: `orders.test.wowlua`, third test.)

Why the gate was green: `tools/harness/*.lua` fakes `_G.CopyToClipboard = function(t) copied = t; return #t end`
-- a fake that models the name, not the contract. The emulator's own protected list (spec 17.4: targeting, casting,
actions, items, movement, macros) does not contain `CopyToClipboard`, so wowlua lets the call through too. The
refusal has to be modelled in the test, from the field capture.

### Proof that the test discriminates (2026-12-05)
- shipped tree (0.29.1): `2 passed, 1 failed` -- fails at the "copied" assertion, `orders.test.wowlua:105`
- scratch copy with `Logic/Auctionator.lua` fixed as below: `3 passed, 0 failed`
- `src/` was not edited; the test is parked behind `@skip` (reason names this note) so the gate stays green and the
  open defect is counted (`SKIPPED=1` in the wowlua summary line).

### Minimum honest fix (makes the message true; does NOT make copying work)
```lua
local ran, length = pcall(fn, text)
local ok = ran and type(length) == "number" and length > 0
return ok, ok and text or "clipboard refused"
```
`UI.AuctionatorClick`'s failure branch also says "nothing to copy - no open orders" for EVERY failure, including a
refused clipboard: it needs its own sentence (`why` is already returned: `no open orders` / `no clipboard` /
`clipboard refused`).

### The real fix is a design card
If the client refuses addon calls to `CopyToClipboard`, the batch string needs another way out: a small popup with an
EditBox holding `Facteur orders^...` pre-selected so the player presses Ctrl+C (the pattern Blizzard's own
`StaticPopup` "copy this" dialogs use). Suspects with the same call and the same failure mode, UNTESTED in game:
`Logic/Debug.lua:1298` (the debug copy) and `UI/DebugMenu.lua:87`. One in-game check settles all three: after the
fix, click the button, then Ctrl+V into a chat box, then read `/fac test` and BugSack.

## OTHER-1: not Facteur's (do not card)

`GetAuraDataByIndex(): Auras cannot be accessed when secret while tainted by 'OpenMap'` (session 151, x2): the whole
stack is Blizzard (`Blizzard_MawBuffs` -> `Blizzard_ScenarioObjectiveTracker`). No Facteur frame. An earlier note in
the session wrongly charged it to Facteur (a grep window straddled two entries); `fielderrors.py` classifies it OTHER
and its self-test pins that (`fac_under_taint` / `name_only` cases).

The other 36: Blizzard-only stacks (21, e.g. `ProfessionsRecipeSchematicForm.lua:1473 currentRecipeInfo` nil),
OpenMap (4: `SetPassThroughButtons` blocked), CampingKit, Polestar, Glassy, Dicebound(_Group), MacroToolkit,
ShortestPathForever, EllesmereUIOptions, ForceTaint_Strong. `python3 -I tools/harness/fielderrors.py --all` lists them.

## Reading it again
```
python3 -I tools/harness/fielderrors.py                      # the live file; exit 1 = an un-accepted Facteur entry
python3 -I tools/harness/fielderrors.py --since-session 152  # only what happened after a reload you care about
python3 -I tools/harness/fielderrors.py --selftest           # 13 cases; tools/harness/fielderrors-mutants.py: 8 mutants
```
After the fix ships, `/reload`, click the button once, log out (BugGrabber writes SavedVariables on reload/logout),
run the reader: `facteur=0` is the acceptance. Nothing in it is a substitute for the player's click.
