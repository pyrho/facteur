#!/usr/bin/env python3
"""mutate-qm210.py -- prove the conjured refusal lives at the DECISION (QM-210).

QM-210: the player's rule "do not attempt to mail conjured items" reaches the
verdict now, not only Mail:Fill. Judge.lua answers `keep` for a conjured stack,
the cap pass skips it as kind `conjured` (so /fac debug's `skipped=` counts it
and no surplus row is built), Judge.DeliveryTo returns nil for one (so no panel,
no FirstDelivery entry and no Fill items list can carry it), and
Judge:SetOverride refuses a mail / auction / targeted-disenchant call on it.

mailmoney.lua blocks [60]-[62] drive the production pass (Scan -> Verdict ->
ApplyKeepCounts) plus a REAL Fill of a mixed pile, and the counters are the
assertion: `refusedConjured=0 this session` means the QM-159 gate was never
reached -- nothing was ATTEMPTED, which is what the card asks for.

  ML  the verdict rule is gone (a conjured stack is judged like any other item)
      -> kills "[60] a conjured stack over its floor is KEEP" and the skip count
         (the floor's cap pass turns the row into "mail 12 to Amelia" again)
  MS  the skip kind is gone (the cap pass treats it as surplus)
      -> kills the same two checks from the other side: the row is rewritten
  MD  the DeliveryTo guard is gone (a stale mail row reaches Fill again)
      -> kills "[60] a stale mail row on a conjured stack has no delivery" and
         "...FirstDeliveryFrom stages nothing for it"
  MW  the write gate is gone (the player can file it for the mailbox again)
      -> kills "[60] a mail override on a conjured item is refused"

Run:  python3 tools/harness/mutate-qm210.py [tag ...]
CAUGHT   = the run printed real `FAIL  ` lines naming EVERY expected check.
SURVIVED = PASS lines and no FAIL naming one of them.
INVALID  = the suite never ran, or it stopped before its own end-of-suite
           summary (a truncated run -- mutguard.py), or the pattern is not in
           the file EXACTLY ONCE. An unappliable mutant is a RED (the sweep
           fails on invalid > 0), never a skip.
Env: QM_SRC (the addon dir to copy), QM_MUT (scratch root), QM_REPO, QM_HARNESS.
-- anchors: Logic/Judge.lua: ConjuredEntry, CONJURED_KEEP_WHY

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
REPO_DEFAULT = ("C:/Users/black/wow-addons/quartermaster" if IS_WIN
                else os.path.dirname(os.path.dirname(HERE)))
REPO = os.environ.get("QM_REPO") or REPO_DEFAULT
HARNESS = os.environ.get("QM_HARNESS") or os.path.join(REPO, "tools", "harness")
SRC = os.environ.get("QM_SRC") or os.path.join(REPO, "src", "Facteur")
MUT = os.path.join(os.environ.get("QM_MUT")
                   or os.path.join(REPO, "scratch", "qm-mut-qm210"), "qm210")
NODE = (os.environ.get("QM_NODE") or shutil.which("node")
        or ("C:/Users/black/AppData/Local/hermes/tools/node-26.12.1-win32-x64/node.exe"
            if IS_WIN else "node"))
NODE_PATH = (os.environ.get("NODE_PATH")
             or ("C:/Users/black/.local/facteur-tooling/node_modules" if IS_WIN
                 else "/home/pyrho/.local/facteur-tooling/node_modules"))

JUDGE = "Logic/Judge.lua"

VERDICT = ('    if ConjuredEntry(entry) then\n'
           '        return "keep", Judge.CONJURED_KEEP_WHY\n'
           '    end')
SKIP = '    if ConjuredEntry(entry) then return "conjured" end'
DELIVERY = '    if entry and ConjuredEntry(entry) then return nil end'
WRITE = ('    if entry and ConjuredEntry(entry) and (verdict == "mail" or verdict == "auction"\n'
         '        or (verdict == "disenchant" and to ~= nil)) then\n'
         '        return false, Judge.CONJURED_KEEP_WHY\n'
         '    end')

# The check names blocks [60] print (a substring of the FAIL line is enough).
KEEP = "[60] a conjured stack over its floor is KEEP, never a surplus mail row"
SKIPCOUNT = "[60] ...the cap pass counts it as `conjured`, nothing else"
NODELIVERY = "[60] a stale mail row on a conjured stack has no delivery"
NOSTAGE = "[60] ...and FirstDeliveryFrom stages nothing for it"
REFUSED = "[60] a mail override on a conjured item is refused with the row's sentence"

# (tag, what, file, old, new, needles that must appear in FAIL lines)
MUTANTS = [
    ("ML", "the verdict rule is gone: a conjured stack is judged like any other",
     JUDGE, VERDICT,
     '    if false and ConjuredEntry(entry) then\n'
     '        return "keep", Judge.CONJURED_KEEP_WHY\n'
     '    end',
     (KEEP,)),
    ("MS", "the cap pass treats a conjured stack as surplus",
     JUDGE, SKIP,
     '    if false and ConjuredEntry(entry) then return "conjured" end',
     (KEEP, SKIPCOUNT)),
    ("MD", "a stale mail row on a conjured stack reaches Fill again",
     JUDGE, DELIVERY,
     '    if false and entry and ConjuredEntry(entry) then return nil end',
     (NODELIVERY, NOSTAGE)),
    ("MW", "the player can file a conjured item for the mailbox again",
     JUDGE, WRITE,
     '    if false and entry and ConjuredEntry(entry) and (verdict == "mail" or verdict == "auction"\n'
     '        or (verdict == "disenchant" and to ~= nil)) then\n'
     '        return false, Judge.CONJURED_KEEP_WHY\n'
     '    end',
     (REFUSED,)),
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
        errors="replace", timeout=900,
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
        out = run_node(root, "mailmoney.lua")
        lines = out.splitlines()
        passes = [l for l in lines if l.startswith("PASS")]
        fails = [l for l in lines if l.startswith("FAIL")]
        run_error = [l for l in lines
                     if l.startswith("RUN error") or "LOAD error" in l or l.startswith("SYNTAX")]
        named = {needle: [l for l in fails if needle in l] for needle in needles}
        missing = [needle for needle in needles if not named[needle]]
        if not passes and not fails:
            print("INVALID  %-3s %s -- the suite did not run (SUITE-DID-NOT-RUN)" % (tag, what))
            for l in run_error[:1]:
                print("         " + l[:170])
            invalid += 1
        elif not missing:
            print("CAUGHT   %-3s %s\n         %d PASS / %d FAIL -- %s"
                  % (tag, what, len(passes), len(fails),
                     " | ".join(named[n][0][:110] for n in needles)))
            caught += 1
        else:
            print("SURVIVED %-3s %s\n         %d PASS / %d FAIL (no FAIL naming %s)"
                  % (tag, what, len(passes), len(fails), repr(missing)))
            for l in fails[:2]:
                print("         " + l[:170])
            survived += 1
    print("\ncaught=%d survived=%d invalid=%d of %d" % (caught, survived, invalid, total))
    return 0 if (survived == 0 and invalid == 0) else 1


if __name__ == "__main__":
    sys.exit(main())
