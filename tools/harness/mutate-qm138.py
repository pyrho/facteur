#!/usr/bin/env python3
"""mutate-qm138.py -- prove the Diagnostics version prefix (QM-138) is guarded.

The player ran 0.29.12 while the PM believed 0.29.14 was loaded: a deploy writes
the files, the client only runs them after /reload, and a pasted probe line said
nothing about which build printed it. Every Diagnostics chat line now wears
`Facteur <version> |`, and the Dump's `loaded` line prints the Lua that is running
next to the toc the client read. Each mutant is ONE literal replacement in a copy
of src; tools/harness/debug.lua must print a real `FAIL  <check name>` line.

  MA  a probe bypasses the helper (Posting.Probe prints the raw line again)
  MB  the helper drops the version (the old unversioned line)
  MC  the prefix uses a hard-coded version string instead of ns.version
  MD  the Dump's `loaded` line goes missing
  ME  the toc read is unguarded, so a throwing GetAddOnMetadata kills the Dump
  MF  a toggle confirmation bypasses the helper (the Recorder button prints raw)

Run:  python tools/harness/mutate-qm138.py [tag ...]
CAUGHT   = the run printed a real `FAIL  ` line naming the expected check.
SURVIVED = PASS lines and no FAIL naming it.
INVALID  = the suite never ran (no PASS/FAIL), or the pattern is not in the file
           EXACTLY ONCE. An unappliable mutant is a RED, never a skip.
-- anchors: Logic/Debug.lua: ns.DebugLine, Collect, Join
-- anchors: Logic/Posting.lua: Probe
-- anchors: UI/DebugMenu.lua: ActRecorder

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
MUT = os.path.join(os.environ.get("QM_MUT", REPO + "/scratch/qm-mut-qm138"), "qm138")
NODE = os.environ.get("QM_NODE", "C:/Users/black/AppData/Local/hermes/tools/node-26.12.1-win32-x64/node.exe")
NODE_PATH = os.environ.get("QM_NODE_MODULES", "C:/Users/black/.local/facteur-tooling/node_modules")

DEBUG = "Logic/Debug.lua"
POSTING = "Logic/Posting.lua"
MENU = "UI/DebugMenu.lua"
SUITE = "debug.lua"

# The shipped print tail every probe now ends with (Posting.Probe is the unique
# copy: Market.lua's two are byte-identical to each other).
PROBE_HELPER = ("    local dl = ns.DebugLine\n"
                "    if type(dl) == \"function\" then\n"
                "        local okp, full = pcall(dl, line)\n"
                "        if okp and type(full) == \"string\" then return full end\n"
                "    end\n")
PROBE_RAW = ""
HELPER_BODY = "    local body = v .. \" | \" .. text"
HELPER_NO_VERSION = "    local body = text"
HELPER_VERSION = "    local v = ns.version"
HELPER_HARDCODED = "    local v = \"0.29.14\""
LOADED_JOIN = "    if type(dump.loaded) == \"string\" then lines[#lines + 1] = dump.loaded end"
LOADED_GONE = "    -- (QM-138: the loaded line was dropped by this mutant)"
TOC_GUARDED = "    local fromToc = Try(\"C_AddOns.GetAddOnMetadata\", \"Facteur\", \"Version\")"
TOC_RAW = "    local fromToc = _G.C_AddOns.GetAddOnMetadata(\"Facteur\", \"Version\")"
RECORDER_REPORT = ("    Report(isOn\n"
                   "        and \"recorder ON - Posting's median reads Facteur's stored scans (Midas is the price source)\"\n"
                   "        or \"recorder OFF - Posting's median falls back to Midas and Auctionator\")")
RECORDER_RAW = ("    local say = ns.Print\n"
                "    if type(say) == \"function\" then\n"
                "        pcall(say, isOn\n"
                "            and \"recorder ON - Posting's median reads Facteur's stored scans (Midas is the price source)\"\n"
                "            or \"recorder OFF - Posting's median falls back to Midas and Auctionator\")\n"
                "    end")

# (tag, what, file, old, new, check name that must be caught)
MUTANTS = [
    ("MA", "a probe bypasses the version helper", POSTING, PROBE_HELPER, PROBE_RAW,
     "[8] the Post probe line starts with `Facteur <version> |`"),
    ("MB", "the helper drops the version", DEBUG, HELPER_BODY, HELPER_NO_VERSION,
     "[8] the helper returns `Facteur <version> | <text>`"),
    ("MC", "the prefix uses a hard-coded version string", DEBUG,
     HELPER_VERSION, HELPER_HARDCODED,
     "[8] the prefix follows ns.version, no hard-coded string"),
    ("MD", "the Dump's `loaded` line is missing", DEBUG, LOADED_JOIN, LOADED_GONE,
     "[8] the Dump has a `loaded` line under the header (version, toc, build)"),
    ("ME", "the toc read is unguarded, so a throw kills the Dump", DEBUG,
     TOC_GUARDED, TOC_RAW,
     "[8] a throwing toc read still prints loaded ... toc=? ... and never throws"),
    ("MF", "a toggle confirmation bypasses the helper", MENU, RECORDER_REPORT,
     RECORDER_RAW,
     "[8] every line they printed starts with `Facteur <version> |`"),
]


def fresh(tag):
    dst = os.path.join(MUT, tag)
    if os.path.isdir(dst):
        shutil.rmtree(dst)
    os.makedirs(dst)
    root = dst + "/src"
    shutil.copytree(SRC, root)
    return root, dst


def apply(path, old, new):
    """Replace `old` by `new` ONCE; False when `old` is not there exactly once."""
    with open(path, encoding="utf-8", newline="") as fh:
        text = fh.read()
    if text.count(old) != 1:
        return False
    with open(path, "w", encoding="utf-8", newline="") as fh:
        fh.write(text.replace(old, new, 1))
    return True


def run_node(addon_dir):
    env = dict(os.environ)
    env["NODE_PATH"] = NODE_PATH
    proc = subprocess.run(
        [NODE, HARNESS + "/run.js", addon_dir, HARNESS + "/harness.lua",
         HARNESS + "/" + SUITE],
        cwd=HARNESS, env=env, capture_output=True, text=True, encoding="utf-8",
        errors="replace", timeout=900,
    )
    return mutguard.guard_out(proc)   # QM-253: a run that stops before the suite's
                                      # end line is INVALID, never SURVIVED


def main():
    only = set(sys.argv[1:])
    if not os.path.isdir(MUT):
        os.makedirs(MUT)
    caught = survived = invalid = total = 0
    for tag, what, rel, old, new, needle in MUTANTS:
        if only and tag not in only:
            continue
        total += 1
        root, _dst = fresh(tag)
        target = os.path.join(root, rel)
        if not apply(target, old, new):
            print("INVALID  %-3s APPLY FAILED: %r is not in %s exactly once"
                  % (tag, old[:60], rel))
            invalid += 1
            continue
        out = run_node(root)
        lines = out.splitlines()
        passes = [l for l in lines if l.startswith("PASS")]
        fails = [l for l in lines if l.startswith("FAIL")]
        run_error = [l for l in lines
                     if l.startswith("RUN error") or "LOAD error" in l or l.startswith("SYNTAX")]
        named = [l for l in fails if needle in l]
        if not passes and not fails:
            print("INVALID  %-3s %s -- the suite did not run (SUITE-DID-NOT-RUN)" % (tag, what))
            for l in run_error[:1]:
                print("         " + l[:170])
            invalid += 1
        elif named:
            print("CAUGHT   %-3s %s\n         %d PASS / %d FAIL -- %s"
                  % (tag, what, len(passes), len(fails), named[0][:140]))
            caught += 1
        else:
            print("SURVIVED %-3s %s\n         %d PASS / %d FAIL (no FAIL naming %r)"
                  % (tag, what, len(passes), len(fails), needle))
            if fails:
                print("         " + fails[0][:170])
            survived += 1
    print("\ncaught=%d survived=%d invalid=%d of %d" % (caught, survived, invalid, total))
    return 0 if (survived == 0 and invalid == 0) else 1


if __name__ == "__main__":
    sys.exit(main())
