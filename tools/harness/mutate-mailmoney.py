#!/usr/bin/env python3
"""mutate-mailmoney.py -- prove FILL MAIL's no-item gold path is a rule (QM-117).

QM-117: Main.FillMail resolved the item target and returned "Nothing to mail
right now." when there was none, so the QM-019b gold-only branch (the bank alt
is the only toon the gold rule pays) was unreachable in the player's state --
gold balancing with nothing to send did nothing. mailmoney.lua block [28] reads
the real page back (name box, Send amount, lastFill.result, chat) for six states.

  M1  the early return is back ahead of the gold branch
      -> an empty bag never asks the bank alt (kills "addressed to the bank alt")
  M2  the money is resolved but the fill is addressed to nobody (to dropped)
      -> Mail:Fill refuses "nobody to mail" (kills the same check)
  M3  the gold rule is never asked for the bank alt (money = nil)
      -> the surplus never rides (kills "the surplus is on it: 250g")
  M4  every refusal prints the generic line instead of the gold rule's sentence
      -> "under the keep" and "no bank alt" lose their numbers (kills the
         keep-sentence check)

Run:  python tools/harness/mutate-mailmoney.py [tag ...]
CAUGHT   = the run printed real `FAIL  ` lines naming EVERY expected check.
SURVIVED = PASS lines and no FAIL naming one of them.
INVALID  = the suite never ran, or it stopped before its own end-of-suite
           summary (a truncated run -- mutguard.py), or the pattern is not in
           the file EXACTLY ONCE. An unappliable mutant is a RED (the sweep
           fails on invalid > 0), never a skip.
Env: QM_SRC (the addon dir to copy), QM_MUT (scratch root), QM_REPO, QM_HARNESS.
-- anchors: UI/Main.lua: Main.FillMail, MoneyFor, MailTargets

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
                   or os.path.join(REPO, "scratch", "qm-mut-qm117"), "qm117")
NODE = (os.environ.get("QM_NODE") or shutil.which("node")
        or ("C:/Users/black/AppData/Local/hermes/tools/node-26.12.1-win32-x64/node.exe"
            if IS_WIN else "node"))
# QM-117: fengari/luaparse live OUTSIDE the 24 h scratch prune now; honour a
# caller's NODE_PATH first so a frozen export keeps working.
NODE_PATH = (os.environ.get("NODE_PATH")
             or ("C:/Users/black/.local/facteur-tooling/node_modules" if IS_WIN
                 else "/home/pyrho/.local/facteur-tooling/node_modules"))

MAIN = "UI/Main.lua"

TARGET = ("    local to = MailTargets(rows)[1]\n"
          "    if to == \"?\" then to = nil end          -- a mail row with no usable name")
GOLD_TO = "        to, items = bank, {}                -- QM-010's gold-only mail"
GOLD_MONEY = "        money, moneyHint = MoneyFor(bank)"
GOLD_REFUSAL = '            ns.Print(moneyHint or "Nothing to mail right now.")'

# The check names block [28] prints (a substring of the FAIL line is enough).
ADDRESSED = "[28] empty bags + bank alt + surplus: the mail is addressed to the bank alt"
SURPLUS = "[28] ...and the surplus is on it: 250g"
KEEP_SENTENCE = "[28] ...chat carries the keep sentence verbatim"

# (tag, what, file, old, new, needles that must appear in FAIL lines)
MUTANTS = [
    ("M1", "the empty-target early return is back ahead of the gold branch", MAIN, TARGET,
     TARGET + "\n    if not to then ns.Print(\"Nothing to mail right now.\") return end",
     (ADDRESSED,)),
    ("M2", "the surplus is resolved but the fill is addressed to nobody", MAIN, GOLD_TO,
     "        items = {}                          -- (mutant: no recipient)", (ADDRESSED,)),
    ("M3", "the gold rule is never asked for the bank alt", MAIN, GOLD_MONEY,
     "        money, moneyHint = nil, nil", (SURPLUS,)),
    ("M4", "every refusal prints the generic line, not the gold rule's sentence", MAIN,
     GOLD_REFUSAL, '            ns.Print("Nothing to mail right now.")', (KEEP_SENTENCE,)),
]


def fresh_copy(tag):
    dst = os.path.join(MUT, tag)
    if os.path.isdir(dst):
        shutil.rmtree(dst)
    os.makedirs(dst)
    shutil.copytree(SRC, dst + "/src")
    return dst + "/src"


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
