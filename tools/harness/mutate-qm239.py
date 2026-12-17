#!/usr/bin/env python3
"""mutate-qm239.py -- prove the QM-239 pins catch the digest's two defects.

QM-239 is the session digest (Logic/Digest.lua) assembled from the inbound mail
ledger (Logic/Credits.lua). The behavioural suite is `digest.lua`; blocks [2] and
[3] carry this card's acceptance 2 and 3.

  MA  the account-wide stamp is NOT advanced after the print (the `D.Stamp` call
      in D.Run is dropped). The next run re-reads the same mail, so the digest
      repeats its sold/returned lines and db.digest.at stands still.
      -> kills "[3] the second run does NOT repeat ..."
  MB  a zero-valued row is printed (SoldLine accepts soldMails == 0). A quiet
      session then prints a `sold 0 mails` row instead of the one honest line.
      -> kills "[2] a quiet session prints exactly one line"
  MC  the ONE flag reader (`D.Enabled`) ignores an explicit `false`, so the
      SETTINGS switch and the login path both stop honouring OFF.
      -> kills "[6] flag off: the login path prints nothing"
  MD  the login path skips the flag check entirely (the `D.Enabled()` guard in
      D.Schedule's callback is deleted), so OFF still prints on login.
      -> kills "[6] flag off: the login path prints nothing"
  ME  the auction-invoice guard in Credits.InboxKind is dropped, so every
      item-bearing mail reads `returned` and every gold mail reads `sold` -- the
      player's own Mail fill main->alt prints as "returned ... no buyer".
      -> kills "[8] a player-sent package is LOGGED as `other`"

Run:  python3 tools/harness/mutate-qm239.py [MA MB MC MD ME]
CAUGHT   = the run printed real `FAIL  ` lines naming EVERY expected check.
SURVIVED = PASS lines and no FAIL naming one of them.
INVALID  = the suite never ran, or it stopped before its own end-of-suite
           summary (a truncated run -- mutguard.py), or the pattern is not in
           the file EXACTLY ONCE. An unappliable mutant is a RED (the sweep
           fails on invalid > 0), never a skip.
Env: QM_SRC (the addon dir to copy), QM_MUT (scratch root), QM_REPO, QM_HARNESS.
-- anchors: Logic/Digest.lua: D.Run, SoldLine, D.Enabled, D.Schedule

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

IS_WIN = (os.name == "nt")
HERE = os.path.dirname(os.path.abspath(__file__))
REPO_DEFAULT = (os.environ.get("QM_REPO")
                or os.path.dirname(os.path.dirname(HERE)))
REPO = REPO_DEFAULT
HARNESS = os.environ.get("QM_HARNESS") or os.path.join(REPO, "tools", "harness")
SRC = os.environ.get("QM_SRC") or os.path.join(REPO, "src", "Facteur")
MUT = os.path.join(os.environ.get("QM_MUT")
                   or os.path.join(REPO, "scratch", "qm-mut-qm239"), "qm239")
NODE = (os.environ.get("QM_NODE") or shutil.which("node")
        or ("C:/Users/black/AppData/Local/hermes/tools/node-26.12.1-win32-x64/node.exe"
            if IS_WIN else "node"))
NODE_PATH = (os.environ.get("NODE_PATH")
             or ("C:/Users/black/.local/facteur-tooling/node_modules" if IS_WIN
                 else "/home/pyrho/.local/facteur-tooling/node_modules"))

DIGEST = "Logic/Digest.lua"
CREDITS = "Logic/Credits.lua"
SUITE = "digest.lua"

# the stamp write, as it ships inside D.Run
STAMP = "    D.Stamp(stamped or now)"
STAMP_MUT = "    -- mutant qm239 MA: the stamp is not advanced"

# the zero guard, as it ships at the top of SoldLine
ZERO = "    if not agg or (agg.soldMails or 0) <= 0 then return nil end"
ZERO_MUT = "    if not agg or (agg.soldMails or 0) < 0 then return nil end"

# the ONE reader, as it ships in D.Enabled
READER = "    return not (type(flags) == \"table\" and flags.digest == false)"
READER_MUT = "    return true"

# the login gate, as it ships inside D.Schedule's timer callback
GATE = "        if not D.Enabled() then return end\n"
GATE_MUT = "        -- mutant qm239 MD: the OFF flag is ignored on the login path\n"

# the auction-mail guard, as it ships at the top of InboxKind (Credits.lua)
GUARD = "    if invoice == nil then return nil end\n    if invoice ~= \"seller\" then return \"other\" end\n"
GUARD_MUT = "    -- mutant qm239 ME: the auction-invoice guard is dropped\n"

STAMP_NEEDLE = "the second run does NOT repeat"
QUIET_NEEDLE = "a quiet session prints exactly one line"
FLAG_NEEDLE = "flag off: the login path prints nothing"
PACKAGE_NEEDLE = "a player-sent package is never logged as an auction mail"

# (tag, what, file, old, new, needles)
MUTANTS = [
    ("MA", "the account-wide stamp is not advanced (the next run re-reports)",
     DIGEST, STAMP, STAMP_MUT, (STAMP_NEEDLE,)),
    ("MB", "a zero-valued row is printed (a quiet session says sold 0)",
     DIGEST, ZERO, ZERO_MUT, (QUIET_NEEDLE,)),
    ("MC", "the reader ignores an explicit false (the switch does nothing)",
     DIGEST, READER, READER_MUT, (FLAG_NEEDLE,)),
    ("MD", "the login path skips the flag check (OFF still prints)",
     DIGEST, GATE, GATE_MUT, (FLAG_NEEDLE,)),
    ("ME", "the auction-invoice guard is dropped (a player's mail reads as an auction)",
     CREDITS, GUARD, GUARD_MUT, (PACKAGE_NEEDLE,)),
]


def fresh_copy(tag):
    dst = os.path.join(MUT, tag)
    if os.path.isdir(dst):
        shutil.rmtree(dst)
    os.makedirs(dst)
    shutil.copytree(SRC, os.path.join(dst, "src"))
    return os.path.join(dst, "src")


def apply(root, rel, old, new):
    """Replace `old` by `new` ONCE; False when `old` is not there exactly once."""
    path = os.path.join(root, rel)
    with open(path, encoding="utf-8", newline="") as fh:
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
        errors="replace", timeout=1200,
    )
    return mutguard.guard_out(proc)   # QM-253: a run that stops before the suite's
                                      # end line is INVALID, never SURVIVED


def main():
    only = set(sys.argv[1:])
    if not os.path.isdir(MUT):
        os.makedirs(MUT)
    caught = survived = invalid = total = 0
    for tag, what, rel, old, new, needles in MUTANTS:
        if only and tag not in only:
            continue
        total += 1
        root = fresh_copy(tag)
        if not apply(root, rel, old, new):
            print("INVALID  %-3s APPLY FAILED: %r is not in %s exactly once"
                  % (tag, old[:60], rel))
            invalid += 1
            continue
        out = run_node(root, SUITE)
        lines = out.splitlines()
        passes = [l for l in lines if l.startswith("PASS")]
        fails = [l for l in lines if l.startswith("FAIL")]
        run_error = [l for l in lines
                     if l.startswith("RUN error") or "LOAD error" in l or l.startswith("SYNTAX")]
        named = [l for l in fails if any(n in l for n in needles)]
        missing = [n for n in needles if not any(n in l for l in fails)]
        if not passes and not fails:
            print("INVALID  %-3s %s -- the suite did not run (SUITE-DID-NOT-RUN)" % (tag, what))
            for l in run_error[:1]:
                print("         " + l[:170])
            invalid += 1
        elif named and not missing:
            print("CAUGHT   %-3s %s\n         %d PASS / %d FAIL -- %s"
                  % (tag, what, len(passes), len(fails), named[0][:150]))
            caught += 1
        else:
            print("SURVIVED %-3s %s\n         %d PASS / %d FAIL (no FAIL naming %r)"
                  % (tag, what, len(passes), len(fails), missing or needles))
            if fails:
                print("         " + fails[0][:170])
            survived += 1
    print("\ncaught=%d survived=%d invalid=%d of %d" % (caught, survived, invalid, total))
    return 0 if (survived == 0 and invalid == 0) else 1


if __name__ == "__main__":
    sys.exit(main())
