#!/usr/bin/env python3
"""QM-062 mutation sweep.

-- anchors: Core/Core.lua: ns.version

Two harness guards are only worth having if they can go red for the right
reason, so each mutant below is one broken tree and one suite run:

  D1  the version guard is the PAIR, not a number
        V1  the toc is bumped, Core keeps the old ns.version   -> must FAIL
        V2  Core is bumped, the toc keeps the old version      -> must FAIL
        V3  BOTH are bumped to a version this suite never saw  -> must stay
            GREEN (a guard that pins the current number in any other spelling is
            not a guard, it is the bug this card removes)
        V4  the version goes backwards (0.0.1)                 -> must FAIL
            (the debug header's floor is a floor, not a snapshot)
        V5  the version reaches the NEXT MAJOR (0.26.x -> 1.0.0) -> must stay
            GREEN: the old floor check compared major == 0 and would have been
            red for that ship

  D2  the OUTLINE headroom at the player's low scales
        H2  the model charges the +2 to every face, plain too  -> must FAIL
            (the plain-label control is what says so)

  QM-084 retired six mutants here (V1-V3, H1, S1, S2): the code and the suite
  they mutated are gone. Why, per mutant, is written above MUTANTS -- the short
  version is that goldtransfers.lua died with Logic/Transfers.lua in 0.27.0 and
  QM-071 removed the per-button outline box. They were found by the sweep, not by
  a reader, which is the whole point of tools/harness/mutations.sh.

  QM-086 re-homed the version PAIR (V1-V3): toccheck.sh now asserts
  ## Version: == ns.version and the 0.12.0 floor, and mutate-versionpair.py
  proves it with a toc-only bump, a Core-only bump, two green controls and a
  below-floor bump. V4/V5 stay HERE because debug.lua still owns what the debug
  header REPORTS about the version; the pair is the toc gate's job, not its.

Run:  python tools/harness/mutate-qm062.py
CAUGHT  = the run printed a real `FAIL  ` line.
SURVIVED= the run printed PASS lines and no FAIL.
INVALID = the suite never ran (no PASS/FAIL), e.g. a load error -- that is not
          a catch, whatever the exit code says.

QM-253: a mutant run counts only when its SUITE reached its own end line. A run
that printed PASS lines and then died -- a Lua error inside a check, a V8
out-of-memory, a reclaimed job -- never printed the suite's summary, so nothing
it printed is scoreable: it is INVALID, never SURVIVED and never CAUGHT.
mutguard.guard_out() (tools/harness/mutguard.py) enforces that here, and
tools/harness/test-mutguard.py proves it for every registered runner.
"""
import os
import re
import shutil
import subprocess
import sys

import mutguard   # QM-253: a mutant run must reach its suite's end line to count

REPO = "C:/Users/black/wow-addons/quartermaster"
HARNESS = REPO + "/tools/harness"
SRC = REPO + "/src/Facteur"
MUT = os.environ.get("QM_MUT", REPO + "/scratch/qm-mut")
NODE = os.environ.get("QM_NODE", "C:/Users/black/AppData/Local/hermes/tools/node-26.12.1-win32-x64/node.exe")
NODE_PATH = os.environ.get("QM_NODE_MODULES", "C:/Users/black/.local/facteur-tooling/node_modules")

SCALES = ("0.5", "0.64", "0.75", "1.0", "1.25")

# QM-062's own rule, applied to this script: the version mutants must not pin a
# version either, or the sweep rots on the next ship exactly the way the guard
# did. {VER} is read out of Core.lua at run time, {NEXT} is that version with its
# patch bumped, {NEXTMAJOR} the next whole major.
# QM-105: mutations.sh runs this sweep against a FROZEN export of the tree
# and hands the tree over in QM_SRC / QM_HARNESS. A hardcoded repo would
# read the LIVE tree instead, so a green mutant could prove bytes nobody ships.
SRC = os.environ.get("QM_SRC", SRC)
HARNESS = os.environ.get("QM_HARNESS", HARNESS)
def current_version():
    with open(SRC + "/Core/Core.lua", encoding="utf-8") as fh:
        m = re.search(r'ns\.version\s*=\s*"([^"]+)"', fh.read())
    if not m:
        raise SystemExit("no ns.version in Core/Core.lua")
    return m.group(1)


# tag, where the mutation lives ("src" -> tree copy, "harness" -> harness copy),
# [(file, exact old text, new text)], suite, expected ("red" | "green")
#
# RETIRED BY QM-084 -- found by the sweep, not by a reader (they had been INVALID
# or SURVIVED for an unknown number of cards):
#
#   V1/V2/V3  their suite was `goldtransfers.lua`, deleted with Logic/Transfers.lua
#             in 0.27.0. QM-086 re-homed the pair onto toccheck.sh: it is now
#             mutate-versionpair.py (toc-only, core-only, both, 1.0.0, below
#             floor, plus an unmutated control). Nothing is lost by their absence
#             here -- the rule they guarded has its own gate and its own mutants.
#   H1        a box is no longer sized from harness.lua's ink model: QM-071 stated
#             the footer box (`26 - 2 * px`), so dropping the model's +2 has
#             nothing left to break. H2 still proves the model is read at all.
#   S1/S2     they mutated `local box = 32 - 2 * px`, the per-button outline
#             reserve QM-071 REMOVED. That rule IS the QM-070 defect; a mutant for
#             it would be proving the bug.
MUTANTS = [
    ("H2-outline-on-every-face", "harness", [
        ("harness.lua",
         'local function HasOutline(flags) return flags:find("OUTLINE", 1, true) ~= nil end',
         "local function HasOutline(flags) return true end"),
    ], "ctafit.lua", "red"),
    ("V4-version-goes-backwards", "src", [
        # 0.0.1 is below the suite's 0.12.0 floor whatever the tree ships, so
        # this mutant never needs re-pointing.
        ("Core/Core.lua", 'ns.version = "{VER}"', 'ns.version = "0.0.1"'),
    ], "debug.lua", "red"),
    ("V5-version-reaches-a-new-major", "src", [
        ("Core/Core.lua", 'ns.version = "{VER}"', 'ns.version = "{NEXTMAJOR}"'),
    ], "debug.lua", "green"),
]


def run_node(addon_dir, harness_lua, suite_lua):
    env = dict(os.environ)
    env["NODE_PATH"] = NODE_PATH
    proc = subprocess.run(
        [NODE, HARNESS + "/run.js", addon_dir, harness_lua, suite_lua],
        cwd=HARNESS, env=env, capture_output=True, text=True, encoding="utf-8",
        errors="replace",
    )
    return mutguard.guard_out(proc)   # QM-253: a run that stops before the suite's
                                      # end line is INVALID, never SURVIVED


def fresh_copy(kind, tag):
    dst = MUT + "/qm062-" + tag
    if os.path.isdir(dst):
        shutil.rmtree(dst)
    os.makedirs(dst)
    if kind == "src":
        shutil.copytree(SRC, dst + "/src")
        return dst + "/src"
    # a harness mutant needs its own harness.lua (run.js still comes from the repo)
    for name in os.listdir(HARNESS):
        if name.endswith(".lua"):
            shutil.copy2(os.path.join(HARNESS, name), dst)
    return dst


def apply(root, rel, old, new):
    path = os.path.join(root, rel)
    with open(path, encoding="utf-8") as fh:
        text = fh.read()
    if old not in text:
        return False
    with open(path, "w", encoding="utf-8", newline="") as fh:
        fh.write(text.replace(old, new, 1))
    return True


def scales_in(fails):
    hit = []
    for line in fails:
        for s in SCALES:
            if ("[headroom %s]" % s) in line or ("[audit %s]" % s) in line:
                if s not in hit:
                    hit.append(s)
    return hit


def main():
    if not os.path.isdir(MUT):
        os.makedirs(MUT)
    ver = current_version()
    major, minor, patch = (int(x) for x in ver.split("."))
    tokens = {"{VER}": ver, "{NEXT}": "%d.%d.%d" % (major, minor, patch + 1),
              "{NEXTMAJOR}": "%d.0.0" % (major + 1)}
    print("tree version: %s -> mutants bump to %s / %s\n"
          % (ver, tokens["{NEXT}"], tokens["{NEXTMAJOR}"]))

    def expand(text):
        for k, v in tokens.items():
            text = text.replace(k, v)
        return text

    caught = survived = invalid = 0
    for tag, kind, edits, suite, expect in MUTANTS:
        root = fresh_copy(kind, tag)
        ok = True
        for rel, old, new in edits:
            if not apply(root, rel, expand(old), expand(new)):
                print("APPLY FAILED %-34s (pattern gone from %s)" % (tag, rel))
                ok = False
                break
        if not ok:
            invalid += 1
            continue
        harness_lua = (root + "/harness.lua") if kind == "harness" else (HARNESS + "/harness.lua")
        suite_lua = (root + "/" + suite) if kind == "harness" else (HARNESS + "/" + suite)
        addon_dir = root if kind == "src" else SRC
        out = run_node(addon_dir, harness_lua, suite_lua)
        lines = out.splitlines()
        passes = [l for l in lines if l.startswith("PASS")]
        fails = [l for l in lines if l.startswith("FAIL")]
        run_error = [l for l in lines if l.startswith("RUN error") or "LOAD FAILED" in l
                     or l.startswith("SYNTAX")]
        if not passes and not fails:
            print("INVALID  %-34s suite did not run (%d output lines)" % (tag, len(lines)))
            if run_error:
                print("         " + run_error[0][:170])
            invalid += 1
            continue
        if expect == "green":
            if fails:
                survived += 1
                print("CAUGHT   %-34s expected GREEN, got %d PASS / %d FAIL"
                      % (tag, len(passes), len(fails)))
                for l in fails[:3]:
                    print("         " + l[:170])
            else:
                caught += 1        # a green control that behaved: it did its job
                print("OK-GREEN %-34s %d PASS / 0 FAIL (a bump the suite never saw)"
                      % (tag, len(passes)))
            continue
        if fails:
            caught += 1
            print("CAUGHT   %-34s %d PASS / %d FAIL" % (tag, len(passes), len(fails)))
            for l in fails[:4]:
                print("         " + l[:170])
            tags = scales_in(fails)
            if tags:
                print("         scales that caught it: " + " / ".join(tags))
        else:
            survived += 1
            print("SURVIVED %-34s %d PASS / 0 FAIL" % (tag, len(passes)))
    print("\ncaught=%d survived=%d invalid=%d of %d"
          % (caught, survived, invalid, len(MUTANTS)))
    return 0 if (survived == 0 and invalid == 0) else 1


if __name__ == "__main__":
    sys.exit(main())
