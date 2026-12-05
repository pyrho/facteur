# Testing Facteur — rules for AI agents

Scope: this repo (`src/Facteur`), client **WoW Forever 16001** (retail-fork Lua 5.1).
Read this before you write code, and again before you claim a card is done.

## The decision: keep the harness, don't rebuild it on busted

The standard "how to test a WoW addon" stack (luacheck + toc-check + busted + wowless) assumes an
addon written on stock WoW. Facteur already has something stricter in `tools/harness/`, and it
exists because stock tools missed real client kills:

| Layer | Standard recipe | Here | Why this instead |
|---|---|---|---|
| Static / syntax | `luac -p`, luacheck | `check.js` (luaparse, Lua **5.1** dialect) + `upvalues.js` | Luacheck cannot see the client's **60-upvalue / 200-locals** compile caps; a 62-upvalue `Main:Build` passed every stock check and killed `/fac` at load. |
| Real compile | `luac -p` | `lua51compile.py` (a real Lua 5.1 via `lupa`) | fengari is 5.3 and never trips a 5.1 limit; this prints the client's own "more than 60 upvalues" message. |
| toc integrity | toc-check (GH Action) | `toccheck.sh` (added 2026-11-30) | Offline, no Action needed; catches both directions. |
| Unit / behaviour | busted + `setupTests.lua` | 14 fengari suites on a **strict stub** (`harness.lua`) | The stub is deliberately hostile: a widget method exists only if the 16001 client has it. Busted would need a new, weaker stub. |
| API correctness | — | `node tools/mcp-lint.js` (hated-wow `wow_lua_lint`, flavor forever) | Nothing else knows this fork's API surface (no `SetGradientAlpha`, no `VENDOR_SHOW`, no bare `GetCursorItem`). |
| Headless client | wowless | **not available** | wowless ships retail / classic / classic-era / anniversary products; Forever is a private fork with its own FrameXML. Pre-alpha anyway. |
| Visual | wow-ui-sim | `ux1/ux2/ux3` + `qm013-preview.py` | Suites read back what was drawn (colours, alpha, anchors) from the real handlers. |
| In-game smoke | separate test addon | **already shipped: `/fac test`** | Guarded PASS/FAIL stages inside the addon; no second addon to maintain, no input automation. |

Do not port this to busted, do not add luacheck/stylua (neither is installed, and a formatter pass
would rewrite 9k lines of hand-tuned UI for no test value), do not try wowless.

## The gate: what "green" means

Four commands, from the repo root. Every one prints something you can paste.

```bash
bash tools/harness/runall.sh            # parse + real 5.1 compile + 14 suites (PASS/FAIL counts)
bash tools/harness/toccheck.sh          # toc <-> tree agree, both directions
node tools/mcp-lint.js                  # WoW API lint -> notes/lint-forever.txt (~15 s)
```

```bash
bash tools/harness/foreverrules.sh      # Forever author checklist as greps (~1 s); exit 1 on a FAIL
```

`foreverrules.sh` (2026-12-05) is the static half of the wowforeverguides.com developer-guide
checklist: toc is 16001 · no `goto`/`//`/`_ENV`/`require`/`io`/`os` · no bare `GetItemInfo`/`GetSpellInfo`/
talent globals · no `COMBAT_LOG_EVENT_UNFILTERED` · no `ChatFrame_OpenChat`/`ChatEdit_ActivateChat`/
`SetSuperTrackedUserWaypoint`/`loadstring_untainted`. It WARNs (never fails) on `WOW_PROJECT_ID`
branches, unit reads with no `issecretvalue`, a SavedVariable not tied to `ADDON_LOADED`. Proven both
ways: clean on `src`, on the install, and FAIL on a copy with one injected violation per rule. The
guide's claims are community/press reports, so only rules the hated-wow API index also backs may FAIL.
It scans live files only (the install carries `backups/` and `.bak-*` twins the toc never loads).
Not yet wired into `runall.sh`: add it there when you want it to gate a release.

After a deploy, run the first two **against the install**, not the repo:

```bash
INST="/c/Program Files (x86)/Battle.net/World of Warcraft/_forever_/Interface/AddOns/Facteur"
bash tools/harness/runall.sh "C:/Program Files (x86)/Battle.net/World of Warcraft/_forever_/Interface/AddOns/Facteur"
bash tools/harness/toccheck.sh "$INST"
```

Healthy tree, 2026-11-30 (`Facteur` 0.19.3): `17 ok, 0 failed` · `compiled ok=17 FAIL=0` ·
**14 suites, 1000 checks, 0 FAIL** · `OK toc: 17 files listed` · lint `0 error(s), 0 warning(s)`.

Environment (only needed when you call node/`compile51.sh` directly — `runall.sh` sets these itself):

```bash
export PATH="/c/Users/black/AppData/Local/hermes/tools/node-26.12.1-win32-x64:$PATH"
export NODE_PATH="C:/Users/black/.local/facteur-tooling/node_modules"
# lua51compile.py needs lupa:  export PYTHONPATH="C:/Users/black/.local/facteur-tooling/lupa51"
#   NEVER point tooling at cache/scratch: Hermes prunes scratch entries idle for 24 h. On 2026-12-05 that deleted
#   scratch/luacheck/node_modules and 254 mutants went INVALID at once ("the suite did not run", not "survived").
#   `bash tools/harness/ensure-tooling.sh` restores the durable folder (copies from scratch or installs).
```

Native node/python want Windows paths (`C:/...`), not `/c/...`. Paths with spaces go to
`compile51.sh` as a quoted argument — it passes an array; the old `runall.sh` word-split them and
"compiled" nothing while printing `FAIL=2`.

## Non-negotiable rules

Each of these is a failure this addon has already shipped once. They are not style advice.

1. **Count lines, never exit codes.** `run.js` exits 0 while printing `FAIL` lines, and
   `autocomplete.lua` prints no total. Gate on `grep -c '^PASS'` / `grep -c '^FAIL'`. A suite that
   prints `PASS=0 FAIL=0` did not run (bad path, `LOAD FAILED`) — that is never green.
2. **Green is not evidence until a mutant dies.** For every new check: copy `src` into
   `scratch/qm-mut/<tag>-N`, break exactly one line with `python` (`s.replace(a,b,1)`), run the suite
   against the copy, and require a `FAIL` naming **that** check. The `mutate-*.sh` scripts are the
   pattern; they count `SYNTAX` / `LOAD FAILED` as caught, so run `check.js` first.
3. **Your fixture must reach the branch you claim to test.** Every suite stubs
   `GetInventoryItemLink` as nil-for-all or same-link-for-all, so `Judge:Upgrade`'s **empty-slot**
   branch (one hand filled, one empty) is invisible to all 1000 checks — a 30 iLvl one-hander reads
   `keep / Upgrade for you` on a toon wearing an iLvl 60 two-hander (proof:
   `scratch/qmreview/proof-offhand.lua`). Write the world where main hand and off hand differ.
   Two more things the stub **structurally cannot** model, so a green suite is never evidence for
   them: (a) **frame occlusion** — a mouse-enabled frame at a higher frame level eats every click on
   the rows below it; (b) **a legacy global's return order** — `GetProfessionInfo` returns
   `name, texture, rank, maxRank, numSpells, spellOffset, skillLine, …` (proof:
   `wow_ui_grep '= GetProfessionInfo\(' pkg=Blizzard_Professions`), so unpacking six names silently
   puts `spellOffset` in the `skillLine` slot. Both were shipped-broken with 1000 green checks.
4. **A new `.lua` needs three wirings or it is dead on arrival:** the `.toc`, `run.js`'s hard-coded
   file list, and `runall.sh`'s suite loop. `toccheck.sh` catches the first only. Test files live in
   `tools/harness/`, never in `src/` — the suites must not appear in the TOC.
5. **Watch the compile caps.** `check.js` prints `upvalues max=N/60, locals max=N/200` per file and
   WARNs over 40 (target). Today the worst is `UI/Main.lua` at 38. A UI card that adds one more
   chunk-local to `Main:Build` can cross 60 and the client refuses the **whole addon** at load —
   every suite still green. Split into `Main.BuildX(...)` parts hung on `Main`, and prove it is pure
   movement with `upvalues.js --globals` (same globals, no new ones).
6. **fengari is Lua 5.3; the client is 5.1.** No `//`, no `table.unpack`, no `goto`; `("%d"):format(1.5)`
   errors on 5.1 (floor first); `tostring(100.0)` differs — never build UI text from a float.
7. **API facts come from the client, not memory.** Call `wow_api_search` / `wow_api_type_search` /
   `wow_api_diff` with `flavor: "forever"` before coding to a name, and `wow_ui_grep` before coding
   to a Blizzard frame or handler. Forever is not Classic: `VENDOR_SHOW`, `SellItem`,
   `GetMouseFocus()`, bare `GetCursorItem()`, `GetAddOnMetadata` and `SetGradientAlpha` do **not**
   exist here; selling is `C_Container.UseContainerItem` while `MerchantFrame:IsShown()` and
   `selectedTab ~= 2`; `CreateTexture`'s 4th arg is clamped to `[-8, 7]` and an over-cap call aborts
   the frame's whole build silently.
8. **Never automate the game.** No key sends, no clicks into the client, no path-following. Protected
   frames, taint, real combat/merchant/mailbox events and texture-sublevel behaviour are tested by a
   human typing a command (below), not by an agent driving the client.
9. **Degrade loudly.** A guarded call that silently returns nil has cost us two whole versions of
   gold never riding a mail. Every refusal keeps a chat line with the numbers; every `/fac debug`
   section ends up in `tools/harness/debug.lua`'s `SECTION_HEADERS` or the "one line per section"
   check fails.

## Where a check belongs

| Suite | OWNS |
|---|---|
| `harness.lua` | module wiring, routing, `ns.Call` bookkeeping |
| `autocomplete.lua` | the behaviour core (verdicts, gold, keep counts) |
| `mailmoney.lua` | the Send Mail page money path (models Blizzard's `pressSend`) |
| `splitstack.lua` | keep-cap stack splitting, cursor, bag families |
| `ux1.lua` | grouped window, chips, filter, drawing read-back |
| `ux2.lua` | selection, bulk bar, `ApplyVerdict`, drag |
| `ux3.lua` | settings chrome, skin tokens |
| `debug.lua` | `/fac debug` sections |
| `qm014` / `qm016` / `qm017` / `qm018` / `qm019` | one card each (gold-on-Fill, DE routing, row aggregation, drag-drop, vendor panel) |
| `syndicator.lua` | the read-only Syndicator bridge |
| `pricing.sh` + `tools/qm002/` | CJ price parsing against real save data |

Add a case to the owning suite before adding a suite. A new suite is justified only for a new
subsystem with its own event frame (as `qm019` was).

## The human step (the only route for client-only failures)

When a window is blank, half-drawn, missing, or a click does nothing while every suite is green, ask
for **in-game output**, never a guess:

- `/fac test` — guarded PASS/FAIL per stage plus notes: the scan's slot fields, a `gear probe:` line
  (class/subclass/equipLoc/ilvl/bound — what a Judge verdict needs to be reproduced), build/show
  errors. This is the smoke test; run it after every deploy.
- `/fac debug` — state dump (`Judge.last`, `Scan.last`, call-error counters, prices/DE/Syndicator
  status). `/fac debug mail` — the mail/money path with the method that actually took the amount.
- `/fac rescan`, `/fac clear`, `/fac who <name> <role>`, `/fac gold` — the rest of the surface.

Paste the whole block back. Treat a PASS line as "the code ran", not as "the feature works".
