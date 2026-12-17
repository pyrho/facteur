#!/usr/bin/env python3
"""mutate-qm214.py -- the + ITEM popup: sized to its content, honest about its
press, and alive to the keyboard in BOTH of its states.

QM-214 replaced the popup's fixed 340x200 backdrop with a height computed from
what is on screen (no result block = no result height). The defect it fixes is
exactly the one the player reported: a 340x200 box whose content stopped near
160, so the empty band under the last row made the popup read as broken.

Round 1's review found three holes the suite could not see, so each is a named
mutant here -- a pin that cannot fail on the broken version is not a pin:

  fixed    AddLayout hands the frame the OLD fixed 340x200 again, so the footer
           stops floating on the content's last line
           -> "[15] an empty search is exactly its content tall -- no dead band"
  oldready AddSync enables ADD only on a click, never on a typed NAME, while the
           press would have resolved it -- the button lies about its own press
           -> "[15] a typed item NAME enables ADD (the press resolves it)"
  nokey    the popup's own OnKeyDown path is gone: the picked state hides the
           field, so Escape/Enter die exactly where the card adds a state
           -> "[15] Escape closes the popup from the PICKED state (popup key path)"
  nofocus  the key path no longer stands down while the field is typing -- one
           Enter would submit twice
           -> "[15] ...and the popup stands down while the field has focus"
  notip    the typed-name branch of ADD's tooltip is gone: a ready ADD still
           says `pick an item first`
           -> "[15] ...and its tooltip names the query it would resolve"
  noprimary the `__primary` name on ADD is gone while ADD is LIVE (the euitheme
           audit opens the popup and types an id first), so its accent border is
           a stray instead of the named primary action
           -> "[2] ...and the primary action was IN the sweep (ADD's accent border)"

Run:  python3 tools/harness/mutate-qm214.py [tag ...]
CAUGHT   = a real `FAIL  <check name>` line naming the check above.
SURVIVED = PASS lines and no FAIL naming it.
INVALID  = the pattern is not in the file EXACTLY ONCE, or the suite did not run.
           An unappliable mutant is a RED, never a skip.
-- anchors: UI/Stock.lua: AddSync, BuildAdd
-- suites:  stockux.lua, euitheme.lua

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
import tempfile
import mutguard   # QM-253: a mutant run must reach its suite's end line to count

REPO = os.environ.get("QM_REPO", os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__)))))
HARNESS = os.environ.get("QM_HARNESS", REPO + "/tools/harness")
SRC = os.environ.get("QM_SRC", REPO + "/src/Facteur")
NODE = os.environ.get("QM_NODE", "node")
NODE_PATH = os.environ.get("QM_NODE_MODULES", os.path.expanduser("~/.local/facteur-tooling/node_modules"))

STOCK = "/UI/Stock.lua"

FIXED_OLD = """    pop:SetSize(POP_W, height)
    pop:SetHeight(height)"""
FIXED_NEW = """    pop:SetSize(340, 200)
    pop:SetHeight(200)"""

READY_OLD = '    local ready = picked ~= nil or text ~= ""\n'
READY_NEW = '    local ready = picked ~= nil\n'

KEY_OLD = '''    pop:EnableKeyboard(true)
    if type(pop.SetPropagateKeyboardInput) == "function" then
        pop:SetPropagateKeyboardInput(true)
    end
    pop:SetScript("OnKeyDown", function(self, key)
        if type(self.IsShown) == "function" and self:IsShown() == false then return end
        local box = self.box
        if type(box) == "table" and type(box.HasFocus) == "function" and box:HasFocus() then return end
        if key == "ESCAPE" then UI.AddClose()
        elseif key == "ENTER" then UI.AddSubmit() end
    end)'''
KEY_NEW = '    -- the keyboard path is gone (mutation)'

FOCUS_OLD = '        if type(box) == "table" and type(box.HasFocus) == "function" and box:HasFocus() then return end\n'
FOCUS_NEW = ''

TIP_OLD = '''        elseif typed then
            -- a typed NAME resolves at the press (I.Resolve), so the tooltip
            -- names the query rather than claiming nothing is chosen.
            GameTooltip:AddLine("add a floor for " .. tostring(typed))
'''
TIP_NEW = ''

PRIMARY_OLD = '    rawset(pop.add, "__primary", true)\n'
PRIMARY_NEW = ''

MUTANTS = [
    ("fixed", FIXED_OLD, FIXED_NEW,
     "[15] an empty search is exactly its content tall -- no dead band",
     "stockux.lua"),
    ("oldready", READY_OLD, READY_NEW,
     "[15] a typed item NAME enables ADD (the press resolves it)",
     "stockux.lua"),
    ("nokey", KEY_OLD, KEY_NEW,
     "[15] Escape closes the popup from the PICKED state (popup key path)",
     "stockux.lua"),
    ("nofocus", FOCUS_OLD, FOCUS_NEW,
     "[15] ...and the popup stands down while the field has focus (no double submit)",
     "stockux.lua"),
    ("notip", TIP_OLD, TIP_NEW,
     "[15] ...and its tooltip names the query it would resolve",
     "stockux.lua"),
    ("noprimary", PRIMARY_OLD, PRIMARY_NEW,
     "[2] ...and the primary action was IN the sweep (ADD's accent border)",
     "euitheme.lua"),
]


def run(src, suite):
    env = dict(os.environ, NODE_PATH=NODE_PATH)
    p = subprocess.run([NODE, HARNESS + "/run.js", src, HARNESS + "/harness.lua",
                        HARNESS + "/" + suite],
                       cwd=HARNESS, env=env, capture_output=True, text=True, timeout=300)
    out = mutguard.guard_out(p)
    return ([x for x in out.splitlines() if x.startswith("PASS")],
            [x for x in out.splitlines() if x.startswith("FAIL")], out)


def main():
    tmp = tempfile.mkdtemp(prefix="mut-qm214-")
    try:
        base = tmp + "/base"
        shutil.copytree(SRC, base)
        # every suite a mutant names must be green BEFORE anything is scored
        for suite in sorted({m[4] for m in MUTANTS}):
            passes, fails, out = run(base, suite)
            print("baseline %s: %d PASS / %d FAIL" % (suite, len(passes), len(fails)))
            if not passes or fails or "RUN error" in out:
                print("BASELINE IS NOT GREEN -- refusing to score mutants")
                return 2
        caught = survived = invalid = 0
        for name, old, new, needle, suite in MUTANTS:
            dst = tmp + "/" + name
            shutil.copytree(SRC, dst)
            path = dst + STOCK
            text = open(path, encoding="utf-8").read()
            if text.count(old) != 1:
                print("INVALID %s: needle count=%d" % (name, text.count(old)))
                invalid += 1
                continue
            open(path, "w", encoding="utf-8").write(text.replace(old, new, 1))
            ps, fs, result = run(dst, suite)
            hit = next((line for line in fs if needle in line), None)
            if hit:
                print("CAUGHT %s: %s" % (name, hit))
                caught += 1
            elif not ps and not fs:
                # QM-253: a suite that stopped before its end line leaves no
                # scoreable line at all -- that is INVALID, never SURVIVED.
                print("INVALID %s: the suite did not run (0 PASS / 0 FAIL) %s"
                      % (name, (result.strip().splitlines() or [""])[-1][:140]))
                invalid += 1
            else:
                print("SURVIVED %s: named failure missing (%d PASS / %d FAIL)"
                      % (name, len(ps), len(fs)))
                survived += 1
        print("caught=%d survived=%d invalid=%d of %d"
              % (caught, survived, invalid, len(MUTANTS)))
        return 0 if caught == len(MUTANTS) and invalid == 0 and survived == 0 else 1
    finally:
        shutil.rmtree(tmp)


if __name__ == "__main__":
    raise SystemExit(main())
