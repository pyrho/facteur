#!/usr/bin/env python3
"""mutate-qm096.py -- prove the "short:" list's roster policy, once around the loop.

QM-096, Logic/Syndicator.lua: Short() reports who needs stock. The bank alt is
the SINK for unclaimed surplus (Judge routes it there) and the toon you are on
keeps its own floor locally, so neither is ever reported "short" -- one policy,
applied in Short, inherited by the row hint, the tooltip and /fac debug.

  MA  drop the bank-alt exclusion        -> the row hint names the bank alt again
  MB  skip EVERY name                    -> the roster is empty, "nobody is short"
  MC  apply the exclusion to the sink    -> the surplus no longer reaches the
                                            bank alt (an ALLOCATION check)

Run:  python tools/harness/mutate-qm096.py
CAUGHT   = the run printed a real `FAIL  ` line naming the expected check.
SURVIVED = PASS lines and no FAIL naming it.
INVALID  = the suite never ran (no PASS/FAIL), or the pattern was gone.
-- anchors: Logic/Syndicator.lua: SkipName, Short
-- anchors: Logic/Judge.lua: st.bank
"""
import os
import shutil
import subprocess
import sys

REPO = os.environ.get("QM_REPO", "C:/Users/black/wow-addons/quartermaster")
HARNESS = os.environ.get("QM_HARNESS", REPO + "/tools/harness")
SRC = os.environ.get("QM_SRC", REPO + "/src/Facteur")
MUT = os.environ.get("QM_MUT", REPO + "/scratch/qm-mut-qm096")
NODE = os.environ.get("QM_NODE", "C:/Users/black/AppData/Local/hermes/tools/node-26.12.1-win32-x64/node.exe")
NODE_PATH = os.environ.get("QM_NODE_MODULES", "C:/Users/black/.local/facteur-tooling/node_modules")

SYND = "Logic/Syndicator.lua"
JUDGE = "Logic/Judge.lua"

BANK_SKIP = '        return bank ~= nil and ns.SameToon(name, bank)\n'
ME_SKIP = '        if me ~= "" and ns.SameToon(name, me) then return true end\n'
SINK = '    local sink = ovTo or (not onBank and not sentBy and st.bank) or nil\n'

G_HINT = "[7] QM-096: the row hint names the short toon, not the bank alt"
G_SINK = "[12] the unclaimed surplus still lands on the bank alt (the SINK)"

# (tag, [(file, old, new), ...], [(suite, needle-that-must-appear-in-a-FAIL), ...])
MUTANTS = [
    ("MA-report-the-bank-alt-as-short", [
        (SYND, BANK_SKIP,
         '        return false   -- MUTANT MA: the bank alt is a recipient again\n'),
    ], [("ux4.lua", G_HINT)]),
    ("MB-skip-every-name", [
        (SYND, ME_SKIP,
         '        if name ~= nil then return true end   -- MUTANT MB: nobody is short\n'),
    ], [("qm021.lua", "[1] the roster is Nocturne +14 then Brinwen +5")]),
    ("MC-exclude-the-sink-too", [
        (JUDGE, SINK,
         '    local sink = ovTo or nil   -- MUTANT MC: the bank alt never receives\n'),
    ], [("qm021.lua", G_SINK)]),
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
    return proc.stdout + proc.stderr


def main():
    if not os.path.isdir(MUT):
        os.makedirs(MUT)
    caught = survived = invalid = 0
    for tag, edits, guards in MUTANTS:
        root = fresh_copy(tag)
        applied = True
        for rel, old, new in edits:
            if not apply(root, rel, old, new):
                print("INVALID  %-38s pattern gone from %s" % (tag, rel))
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
                print("INVALID  %-38s %-14s suite did not run" % (tag, suite))
                for l in run_error[:1]:
                    print("         " + l[:170])
                invalid += 1
            elif named:
                print("CAUGHT   %-38s %-14s %d PASS / %d FAIL -- %s"
                      % (tag, suite, len(passes), len(fails), named[0][:110]))
                caught += 1
            else:
                print("SURVIVED %-38s %-14s %d PASS / %d FAIL (no FAIL naming %r)"
                      % (tag, suite, len(passes), len(fails), needle))
                if fails:
                    print("         " + fails[0][:170])
                survived += 1
    total = len(MUTANTS)
    print("\ncaught=%d survived=%d invalid=%d of %d" % (caught, survived, invalid, total))
    return 0 if (caught == total and survived == 0 and invalid == 0) else 1


if __name__ == "__main__":
    sys.exit(main())
