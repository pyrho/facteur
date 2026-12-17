#!/usr/bin/env python3
"""mutate-qm035.py -- prove the QM-035 checks are not vacuous.

-- anchors: UI/Main.lua: Main
-- anchors: UI/Eui.lua: Skin
-- anchors: UI/Skin.lua: Skin

QM-035: Facteur subscribes to EllesmereUI's skin contract (accent, panel,
font, OnLooksChanged) and repaints live, with no palette literal outside the
one fallback table in UI/Skin.lua.

Each mutant copies src/Facteur into scratch/qm-mut/qm035-<n>, changes ONE
thing, and runs euitheme.lua (the suite that owns the promise). A mutant counts
as CAUGHT only when a real ``FAIL`` line naming the expected check appears;
``0 PASS / 0 FAIL`` is SUITE-DID-NOT-RUN and a pattern that no longer exists is
INVALID -- never "caught". The first three mutants are the ones the card names:
(i) no pcall around a reader, (ii) colour cached and never refreshed on
OnLooksChanged, (iii) a hardcoded accent literal outside the fallback table.

    python3 tools/harness/mutate-qm035.py [--keep]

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

REPO = r"C:\Users\black\wow-addons\quartermaster"
SRC = os.path.join(REPO, "src", "Facteur")
HARNESS = os.path.join(REPO, "tools", "harness")
SCRATCH = r"C:\Users\black\AppData\Local\hermes\profiles\mcnabb\cache\scratch"
NODE = r"C:\Users\black\AppData\Local\hermes\tools\node-26.12.1-win32-x64"
MODULES = os.environ.get("QM_NODE_MODULES", "C:/Users/black/.local/facteur-tooling/node_modules")
MUTROOT = os.environ.get("QM_MUT", os.path.join(SCRATCH, "qm-mut"))
SUITE = "euitheme.lua"

MAIN = os.path.join("UI", "Main.lua")
SKIN = os.path.join("UI", "Skin.lua")
EUI = os.path.join("UI", "Eui.lua")

# (name, file, original, replacement, expected FAIL text, what it breaks)
# RETIRED BY QM-086 -- dead mutants found by the triage of the pre-QM-062
# generation. Each line names the card that replaced the code the pattern
# patched (or the release commit when the change landed without its own card).
# The list is the record; nothing leaves without a reason.
#
#   v   fill-is-not-primary -- QM-070 removed the CTA's OUTLINE, and with it the
#       `primary and C.accent or C.borderControl` border the mutant reverted
#       (notes/thinking/QM-070.md). mutate-qm070.py owns the CTA's look.
# QM-105: mutations.sh runs this sweep against a FROZEN export of the tree
# and hands the tree over in QM_SRC / QM_HARNESS. A hardcoded repo would
# read the LIVE tree instead, so a green mutant could prove bytes nobody ships.
SRC = os.environ.get("QM_SRC", SRC)
HARNESS = os.environ.get("QM_HARNESS", HARNESS)
MUTANTS = [
    ("i no-pcall-on-the-accent-reader", SKIN,
     "        local ok, r, g, b = pcall(s.GetAccentColor)\n        if ok and IsNum(r)",
     "        local ok, r, g, b = true, s.GetAccentColor()   -- MUTANT: no pcall\n        if ok and IsNum(r)",
     "[4] throwing readers never propagate",
     "an erroring reader escapes Skin.Accent() and takes the skin callback with it"),
    ("ii refresh-never-wired", EUI,
     "pcall(S.OnLooksChanged, function() RefreshTheme() end)",
     "pcall(S.OnLooksChanged, function() end)   -- MUTANT: the colour is cached for good",
     "[3] the active tab's bar is now green, no reload",
     "OnLooksChanged fires and nothing repaints"),
    ("iii hardcoded-accent-literal", SKIN,
     '    Put("accent", ar, ag, ab, FB.accent[4])',
     '    Put("accent", 0.345, 0.651, 1.0, FB.accent[4])   -- MUTANT: the accent is ours again',
     "[6] no `0.x, 0.y` colour literal outside the fallback table in Skin.lua",
     "a palette literal outside the fallback table (also kills every live-accent check)"),
    ("iv section-header-back-to-accent", MAIN,
     "ns.PaintText(h.label, C.textSection)",
     "ns.PaintText(h.label, C.accent)",
     "[2] [header] the section header label is the white .41 textSection step",
     "the section header wears the accent again (QM-115: it left the accent's job list)"),
    ("vi two-refreshes-per-change", EUI,
     "pcall(S.OnLooksChanged, function() RefreshTheme() end)",
     "pcall(S.OnLooksChanged, function() RefreshTheme(); RefreshTheme() end)",
     "[3] it ran ONE refresh for the whole change",
     "one theme change repaints twice (not batched)"),
    ("vii fonts-not-reapplied", SKIN,
     "        Skin.RefreshFonts()\n        for i = 1, #refreshHooks do",
     "        for i = 1, #refreshHooks do",
     "[3] every fontstring followed the font change",
     "the repaint skips the font"),
    ("viii panel-ignored", SKIN,
     "    local pr, pg, pb, pa = ReadPanel()",
     "    local pr, pg, pb, pa = 0.069, 0.058, 0.047, 0.94   -- MUTANT: the panel reader is never used",
     "[1] the live tokens were rewritten (accent, panel)",
     "the panel reader is never used"),
    ("ix S.GetFont-ignored", SKIN,
     'if s and type(s.GetFont) == "function" then',
     'if false and type(s.GetFont) == "function" then',
     "[1] Skin.FontPath() is the fake path",
     "the contract's font reader is skipped"),
    ("x header-underline-is-accent", SKIN,
     '    local rule = Solid(h, "BORDER", 9, T.divider)',
     '    local rule = Solid(h, "BORDER", 9, T.accent)',
     "[2] the header's underline is a hairline, not the accent",
     "the section underline wears the accent"),
    ("xi textures-forgotten", SKIN,
     "    boundTex[tex] = name and { name, alpha } or nil\n    return tex",
     "    boundTex[tex] = nil\n    return tex",
     "[3] the active tab's bar is now green, no reload",
     "painted textures are not remembered, so a refresh has nothing to repaint"),
    ("xii wrong-type-accepted", SKIN,
     "        if ok and IsNum(r) and IsNum(g) and IsNum(b) then return r, g, b end",
     "        if ok then return r, g, b end",
     "[4] wrong-typed values (strings, booleans, numbers as a font) fall back too",
     "the type check on the accent reader is gone"),
]


def run_suite(addon_dir):
    env = dict(os.environ)
    env["PATH"] = NODE + os.pathsep + env.get("PATH", "")
    env["NODE_PATH"] = MODULES
    proc = subprocess.run(
        ["node", "run.js", (addon_dir if os.name == "posix" else addon_dir.replace("/", "\\")), "harness.lua", SUITE],
        cwd=HARNESS, env=env, capture_output=True, text=True, timeout=600)
    return mutguard.guard_out(proc)   # QM-253: a run that stops before the suite's
                                      # end line is INVALID, never SURVIVED


def score(out_text):
    passes = sum(1 for l in out_text.splitlines() if l.startswith("PASS"))
    fails = [l for l in out_text.splitlines() if l.startswith("FAIL")]
    return passes, fails


def main():
    keep = "--keep" in sys.argv
    os.makedirs(MUTROOT, exist_ok=True)

    base_dir = os.path.join(MUTROOT, "qm035-base")
    if os.path.isdir(base_dir):
        shutil.rmtree(base_dir)
    shutil.copytree(SRC, base_dir)
    base_pass, base_fail = score(run_suite(base_dir))
    print("baseline %-12s %d PASS / %d FAIL" % (SUITE, base_pass, len(base_fail)))
    if base_fail or base_pass == 0:
        print("BASELINE IS NOT GREEN -- refusing to score mutants")
        for line in base_fail[:5]:
            print("   " + line[:160])
        return 2
    if not keep:
        shutil.rmtree(base_dir, ignore_errors=True)

    caught = 0
    missed = []
    invalid = []
    for i, (name, rel, old, new, expect, why) in enumerate(MUTANTS, 1):
        work = os.path.join(MUTROOT, "qm035-%02d" % i)
        if os.path.isdir(work):
            shutil.rmtree(work)
        shutil.copytree(SRC, work)
        path = os.path.join(work, rel)
        with open(path, "r", encoding="utf-8", newline="") as fh:
            text = fh.read()
        if old not in text:
            print("%-34s INVALID  (pattern not found in %s)" % (name, rel))
            invalid.append(name)
            continue
        with open(path, "w", encoding="utf-8", newline="") as fh:
            fh.write(text.replace(old, new, 1))

        out_text = run_suite(work)
        passes, fails = score(out_text)
        if passes == 0 and not fails:
            print("%-34s SUITE-DID-NOT-RUN  (%s)" % (name, why))
            tail = out_text.strip().splitlines()
            if tail:
                print("   " + tail[-1][:200])
            invalid.append(name)
            continue
        named = [l for l in fails if expect in l]
        if named:
            caught += 1
            print("%-34s CAUGHT  %-3d FAIL  named: %s" % (name, len(fails), named[0][:120]))
        elif fails:
            print("%-34s WRONG-FAIL (%d) -- expected %r, got: %s"
                  % (name, len(fails), expect, fails[0][:110]))
            for line in fails[:3]:
                print("     " + line[:150])
            missed.append(name)
        else:
            if "RUN error" in out_text:
                print("%-34s RUN-ERROR (%d PASS, no named FAIL) -- the suite aborted: %s"
                      % (name, passes, [l for l in out_text.splitlines() if "RUN error" in l][0][:140]))
            else:
                print("%-34s SURVIVED (%d PASS) -- %s" % (name, passes, why))
            invalid.append(name)
        if not keep:
            shutil.rmtree(work, ignore_errors=True)

    print("\ncaught=%d survived=%d invalid=%d of %d"
          % (caught, len(missed), len(invalid), len(MUTANTS)))
    if missed:
        print("not caught: " + ", ".join(missed))
    if invalid:
        print("INVALID: " + ", ".join(invalid))
    return 0 if (not missed and not invalid) else 1


if __name__ == "__main__":
    sys.exit(main())
