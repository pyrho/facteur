#!/usr/bin/env python3
"""mutate-qm121.py -- prove the QM-121 character-select checks are not vacuous.

-- anchors: UI/Orders.lua: ToonEnsureList, ToonPick, ToonReset, BuildAdd
            Logic/Orders.lua: O.Toons

Six mutants, one broken tree each, one suite run -- `orders`, the suite that
owns the + ORDER popup and its new character select.

  MA  the list's frame level is not above the popup's: the popover's own
      fields draw through the rows again.
        -> must FAIL: [18e] the list is DIALOG and ABOVE the popup
  MB  picking a roster row does not set the toon: every order goes to the
      default (the playing toon) no matter what was picked.
        -> must FAIL: [18c] picking Nocturne sets the value
  MC  no dedupe on the first word: "Brinwen-Khaz Modan" (Syndicator) and
      "Brinwen Stonecursed" (db.known / UnitName) become two rows.
        -> must FAIL: [18a] ...Brinwen-Realm and Brinwen Stonecursed are ONE row
  MD  the default selection is not the playing toon (the bank alt wins).
        -> must FAIL: [18a] the TOON control is the button, default = the playing toon
  ME  the popup's OnHide no longer closes the list: the roster outlives the
      popup that owns it.
        -> must FAIL: [18e] hiding the popup closes the list
  MF  the ESC sink closes the POPUP instead of the LIST: one Escape dismisses
      the whole form while the roster is open.
        -> must FAIL: [18e] Escape closes the LIST and leaves the popup

Run:  python tools/harness/mutate-qm121.py
CAUGHT   = the run printed the ASSERTION the mutant was aimed at.
CAUGHT?  = it printed some other FAIL -- a broken tree, not proof of this rule.
SURVIVED = PASS lines and no FAIL.
INVALID  = the suite never ran (no PASS/FAIL), e.g. a load error.

QM-253: a mutant run counts only when its SUITE reached its own end line. A run
that printed PASS lines and then died -- a Lua error inside a check, a V8
out-of-memory, a reclaimed job -- never printed the suite's summary, so nothing
it printed is scoreable: it is INVALID, never SURVIVED and never CAUGHT.
mutguard.guard_out() (tools/harness/mutguard.py) enforces that here, and
tools/harness/test-mutguard.py proves it for every registered runner.
"""
import os
import shutil
import subprocess
import sys

import mutguard   # QM-253: a mutant run must reach its suite's end line to count

REPO = "C:/Users/black/wow-addons/quartermaster"
HARNESS = os.environ.get("QM_HARNESS", REPO + "/tools/harness")
SRC = os.environ.get("QM_SRC", REPO + "/src/Facteur")
MUT = os.environ.get("QM_MUT", REPO + "/scratch/qm-mut")
NODE = os.environ.get("QM_NODE", "C:/Users/black/AppData/Local/hermes/tools/node-26.12.1-win32-x64/node.exe")
NODE_PATH = os.environ.get("QM_NODE_MODULES", "C:/Users/black/.local/facteur-tooling/node_modules")

U = "UI/Orders.lua"
L = "Logic/Orders.lua"
SUITE = "orders"

# MA: the list must sit ABOVE its popup.
# QM-123 added a second `list:SetFrameLevel(popLevel + 20)` (the search list), so the needle carries the TOON
# list's own next line to stay unique.
LEVEL = '    list:SetFrameLevel(popLevel + 20)\n    -- directly under the TOON button'
LEVEL_LOW = '    list:SetFrameLevel(popLevel)\n    -- directly under the TOON button'

# MB: the pick writes the selection.
PICK = '        pop.toonValue = entry.name\n'
PICK_DEAD = '        -- QM-121-MB: the pick does not set the toon\n'

# MC: the dedupe guard in O.Toons.
DEDUPE = '        if not key or seen[key] then return end\n'
DEDUPE_OFF = '        if not key then return end\n'

# MD: the default comes from the playing toon's entry.
DEFAULT = '        if e.me then meName = e.name break end\n'
DEFAULT_BANK = '        if e.bank then meName = e.name break end\n'

# ME: the popup's OnHide backstop.
# QM-123 grew the OnHide body (search list + drop poll): the mutant drops only the TOON-list close.
ONHIDE = 'pop:SetScript("OnHide", function()\n        UI.ToonListClose()\n        -- QM-123'
ONHIDE_OFF = 'pop:SetScript("OnHide", function()\n        -- QM-123'

# MF: the ESC sink's close target (anchored on the two lines that only the
# sink has, so the other UI.ToonListClose() call sites cannot match).
ESC_A = ('        self:ClearFocus()\n'
         '        UI.ToonListClose()\n'
         '        if type(S.add) == "table" and S.add.item then S.add.item:SetFocus() end\n')
ESC_B = ('        self:ClearFocus()\n'
         '        UI.AddClose()\n'
         '        if type(S.add) == "table" and S.add.item then S.add.item:SetFocus() end\n')

MUTANTS = [
    ("MA-list-level-not-above-popup", [
        (U, LEVEL, LEVEL_LOW),
    ], "[18e] the list is DIALOG and ABOVE the popup"),
    ("MB-pick-does-not-set-the-toon", [
        (U, PICK, PICK_DEAD),
    ], "[18c] picking Nocturne sets the value"),
    ("MC-no-dedupe-on-the-first-word", [
        (L, DEDUPE, DEDUPE_OFF),
    ], "[18a] ...Brinwen-Realm and Brinwen Stonecursed are ONE row"),
    ("MD-default-is-not-the-playing-toon", [
        (U, DEFAULT, DEFAULT_BANK),
    ], "[18a] the TOON control is the button, default = the playing toon"),
    ("ME-popup-hide-does-not-close-the-list", [
        (U, ONHIDE, ONHIDE_OFF),
    ], "[18e] hiding the popup closes the list"),
    ("MF-escape-closes-the-popup-while-the-list-is-open", [
        (U, ESC_A, ESC_B),
    ], "[18e] Escape closes the LIST and leaves the popup"),
]


def run_node(addon_dir, suite):
    env = dict(os.environ)
    env["NODE_PATH"] = NODE_PATH
    proc = subprocess.run(
        [NODE, HARNESS + "/run.js", addon_dir, HARNESS + "/harness.lua",
         HARNESS + "/" + suite + ".lua"],
        cwd=HARNESS, env=env, capture_output=True, text=True, encoding="utf-8",
        errors="replace",
    )
    return mutguard.guard_out(proc)   # QM-253: a run that stops before the suite's
                                      # end line is INVALID, never SURVIVED


def fresh_copy(tag):
    dst = MUT + "/qm121-" + tag
    if os.path.isdir(dst):
        shutil.rmtree(dst)
    os.makedirs(dst)
    shutil.copytree(SRC, dst + "/src")
    return dst + "/src"


def apply(root, rel, old, new):
    path = os.path.join(root, rel)
    with open(path, encoding="utf-8") as fh:
        text = fh.read()
    if text.count(old) != 1:
        return False
    with open(path, "w", encoding="utf-8", newline="") as fh:
        fh.write(text.replace(old, new, 1))
    return True


def main():
    if not os.path.isdir(MUT):
        os.makedirs(MUT)
    caught = survived = invalid = 0
    for tag, edits, must in MUTANTS:
        root = fresh_copy(tag)
        ok = True
        for rel, old, new in edits:
            if not apply(root, rel, old, new):
                print("APPLY FAILED %-52s (pattern gone from %s)" % (tag, rel))
                ok = False
                break
        if not ok:
            invalid += 1
            continue
        out = run_node(root, SUITE)
        lines = out.splitlines()
        passes = [l for l in lines if l.startswith("PASS")]
        fails = [l for l in lines if l.startswith("FAIL")]
        run_error = [l for l in lines if l.startswith("RUN error") or "LOAD FAILED" in l
                     or l.startswith("SYNTAX") or "load error" in l]
        if not passes and not fails:
            print("INVALID  %-52s suite did not run (%d output lines)" % (tag, len(lines)))
            if run_error:
                print("         " + run_error[0][:170])
            invalid += 1
            continue
        named = [l for l in fails if must in l]
        if fails:
            caught += 1
            state = "CAUGHT  " if named else "CAUGHT? "
            print("%s %-52s %d PASS / %d FAIL  (%s)"
                  % (state, tag, len(passes), len(fails),
                     "named assertion" if named else "NOT the named assertion: " + must))
            for l in (named or fails)[:3]:
                print("         " + l[:170])
        else:
            survived += 1
            print("SURVIVED %-52s %d PASS / 0 FAIL" % (tag, len(passes)))
    print("\ncaught=%d survived=%d invalid=%d of %d"
          % (caught, survived, invalid, len(MUTANTS)))
    return 0 if (survived == 0 and invalid == 0 and caught == len(MUTANTS)) else 1


if __name__ == "__main__":
    sys.exit(main())
