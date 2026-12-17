#!/usr/bin/env python3
"""mutate-qm093.py -- prove the DISENCHANT category on screen, once around the loop.

QM-093, UI/Main.lua + UI/Settings.lua + UI/Tooltip.lua: the fifth verdict gets a
chip (DE), a Disenchant section for the toon who does the work, a place in the
chip cycle, a summary token and a tooltip word -- while a routed row keeps
filing under Mail to <enchanter>.

  MA  section key ignores the destination  -> a regular toon shows `disenchant`
  MB  the chip table misses the tag       -> the chip falls back to `?`
  MC  the settings box saves nothing      -> the role never lands in the save
  MD  the summary counts the routed DE row twice -> mail 2 for one item
  ME  the chip cycle drops disenchant     -> the category is unreachable
  MF  the tooltip word falls back to the tag -> "DE -" on a tooltip

Run:  python tools/harness/mutate-qm093.py
CAUGHT   = the run printed a real `FAIL  ` line naming the expected check.
SURVIVED = PASS lines and no FAIL naming it.
INVALID  = the suite never ran (no PASS/FAIL), or the pattern was gone.
-- anchors: UI/Main.lua: CYCLE, TAG, BuildSections, routedTo, Analyze
-- anchors: UI/Settings.lua: RoleBox, OnEnterPressed
-- anchors: UI/Tooltip.lua: Block, Word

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

REPO = os.environ.get("QM_REPO", "C:/Users/black/wow-addons/quartermaster")
HARNESS = os.environ.get("QM_HARNESS", REPO + "/tools/harness")
SRC = os.environ.get("QM_SRC", REPO + "/src/Facteur")
MUT = os.environ.get("QM_MUT", REPO + "/scratch/qm-mut-qm093")
NODE = os.environ.get("QM_NODE", "C:/Users/black/AppData/Local/hermes/tools/node-26.12.1-win32-x64/node.exe")
NODE_PATH = os.environ.get("QM_NODE_MODULES", "C:/Users/black/.local/facteur-tooling/node_modules")

MAIN = "UI/Main.lua"
SETTINGS = "UI/Settings.lua"
TOOLTIP = "UI/Tooltip.lua"

ROUTED = ('            local routedTo = ((v == "auction" or v == "disenchant") '
          'and DeliveryTo(r)) or nil\n')

TAG_LINE = '    disenchant = "DE",\n'

CYCLE_LINE = 'local CYCLE = { "keep", "bank", "mail", "auction", "disenchant", "vendor", "look" }\n'

SAVE = '        Apply(role.key, self, label)\n'

MAIL_LOOP = ('        if (v == "auction" or v == "disenchant") and DeliveryTo(r) then\n'
             '            d.counts.mail = d.counts.mail + 1\n'
             '        end\n')

WORD = ('    lines[#lines + 1] = { ("%s - %s"):format(Word(row.verdict), reason), tr, tg, tb }\n')

G_SECTION = "[11] ...under mail:<enchanter>, with NO disenchant key"
G_TAG = "[11] ...and the row's own chip reads DE"
G_SAVE = "[15] Enter saves roles.enchanter (account wide)"
G_SUM = "[11] the summary reads the mail pile AND DE 1 (one row, two numbers)"
G_CYCLE = "[14] a chip click on AH walks to DISENCHANT"
G_WORD = "[16] the outgoing tooltip reads Disenchant (the long word, not DE)"

# (tag, [(file, old, new), ...], [(suite, needle-that-must-appear-in-a-FAIL), ...])
MUTANTS = [
    ("MA-section-key-ignores-the-destination", [
        (MAIN, ROUTED,
         '            local routedTo = (v == "auction") and DeliveryTo(r) or nil   -- MUTANT MA\n'),
    ], [("disenchant.lua", G_SECTION)]),
    ("MB-the-chip-table-misses-the-tag", [
        (MAIN, TAG_LINE, '    -- MUTANT MB: the tag is gone\n'),
    ], [("disenchant.lua", G_TAG)]),
    ("MC-the-settings-box-saves-nothing", [
        (SETTINGS, SAVE, '        -- MUTANT MC: Enter no longer saves the role\n'),
    ], [("disenchant.lua", G_SAVE)]),
    ("MD-the-summary-counts-the-routed-row-twice", [
        (MAIN, MAIL_LOOP,
         '        if (v == "auction" or v == "disenchant") and DeliveryTo(r) then\n'
         '            d.counts.mail = d.counts.mail + (v == "disenchant" and 2 or 1)   -- MUTANT MD\n'
         '        end\n'),
    ], [("disenchant.lua", G_SUM)]),
    ("ME-the-chip-cycle-drops-disenchant", [
        (MAIN, CYCLE_LINE,
         'local CYCLE = { "keep", "bank", "mail", "auction", "vendor", "look" }   -- MUTANT ME\n'),
    ], [("disenchant.lua", G_CYCLE)]),
    ("MF-the-tooltip-falls-back-to-the-tag", [
        (TOOLTIP, WORD,
         '    lines[#lines + 1] = { ("%s - %s"):format(tostring(row.verdict or "?"):upper(), reason), tr, tg, tb }   -- MUTANT MF\n'),
    ], [("disenchant.lua", G_WORD)]),
]


def fresh_copy(tag):
    dst = os.path.join(MUT, tag)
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


def run_node(addon_dir, suite):
    env = dict(os.environ)
    env["NODE_PATH"] = NODE_PATH
    proc = subprocess.run(
        [NODE, HARNESS + "/run.js", addon_dir, HARNESS + "/harness.lua", HARNESS + "/" + suite],
        cwd=HARNESS, env=env, capture_output=True, text=True, encoding="utf-8",
        errors="replace", timeout=900,
    )
    return mutguard.guard_out(proc)   # QM-253: a run that stops before the suite's
                                      # end line is INVALID, never SURVIVED


def main():
    if not os.path.isdir(MUT):
        os.makedirs(MUT)
    caught = survived = invalid = 0
    for tag, edits, guards in MUTANTS:
        root = fresh_copy(tag)
        applied = True
        for rel, old, new in edits:
            if not apply(root, rel, old, new):
                print("INVALID  %-44s pattern gone from %s" % (tag, rel))
                applied = False
                break
        if not applied:
            invalid += 1
            continue
        for suite, needle in guards:
            out = run_node(root, suite)
            lines = out.splitlines()
            passes = [l for l in lines if l.startswith("PASS")]
            fails = [l for l in lines if l.startswith("FAIL")]
            run_error = [l for l in lines
                         if l.startswith("RUN error") or "LOAD error" in l or l.startswith("SYNTAX")]
            named = [l for l in fails if needle in l]
            if not passes and not fails:
                print("INVALID  %-44s %-14s suite did not run" % (tag, suite))
                for l in run_error[:1]:
                    print("         " + l[:170])
                invalid += 1
            elif named:
                print("CAUGHT   %-44s %-14s %d PASS / %d FAIL -- %s"
                      % (tag, suite, len(passes), len(fails), named[0][:110]))
                caught += 1
            else:
                print("SURVIVED %-44s %-14s %d PASS / %d FAIL (no FAIL naming %r)"
                      % (tag, suite, len(passes), len(fails), needle))
                if fails:
                    print("         " + fails[0][:170])
                survived += 1
    total = len(MUTANTS)
    print("\ncaught=%d survived=%d invalid=%d of %d" % (caught, survived, invalid, total))
    return 0 if (caught == total and survived == 0 and invalid == 0) else 1


if __name__ == "__main__":
    sys.exit(main())
