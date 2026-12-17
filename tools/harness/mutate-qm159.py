#!/usr/bin/env python3
"""mutate-qm159.py -- prove the conjured mail refusal is a rule (QM-159).

QM-159: the player's rule (2026-12-07) -- conjured items are NEVER mailed. The
gate lives in Logic/Mail.lua's fill path (the verdict keeps its opinion), says
its own sentence at press time, and /fac debug counts the session. mailmoney.lua
block [29] reads the real page back (letter slots, bag slots, chat, lastFill,
Debug.Build) for four states: mixed pile, unnameable item, all-conjured pile, and
a later clean fill.

  MA  the gate never fires -- a conjured stack rides the mail like any other
      -> kills "the normal stack in the same batch still mails" (two attached)
         and the refusal sentence
  MB  an unreadable name counts as conjured (over-refusal)
      -> kills "a nil-flag item (no name to prove) still mails"
  MC  /fac debug always reads 0 this session
      -> kills "counts the session's conjured refusals (1)"
  MD  an all-conjured delivery falls through instead of refusing
      -> kills the refusal sentence and "the mail page was not written"

Run:  python3 tools/harness/mutate-qm159.py [tag ...]
CAUGHT   = the run printed real `FAIL  ` lines naming EVERY expected check.
SURVIVED = PASS lines and no FAIL naming one of them.
INVALID  = the suite never ran, or it stopped before its own end-of-suite
           summary (a truncated run -- mutguard.py), or the pattern is not in
           the file EXACTLY ONCE. An unappliable mutant is a RED (the sweep
           fails on invalid > 0), never a skip.
Env: QM_SRC (the addon dir to copy), QM_MUT (scratch root), QM_REPO, QM_HARNESS.
-- anchors: Logic/Mail.lua: IsConjured, CONJURED_WHY, refusedConjured
-- anchors: Logic/Debug.lua: conjuredSession, refusedConjured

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
                   or os.path.join(REPO, "scratch", "qm-mut-qm159"), "qm159")
NODE = (os.environ.get("QM_NODE") or shutil.which("node")
        or ("C:/Users/black/AppData/Local/hermes/tools/node-26.12.1-win32-x64/node.exe"
            if IS_WIN else "node"))
NODE_PATH = (os.environ.get("NODE_PATH")
             or ("C:/Users/black/.local/facteur-tooling/node_modules" if IS_WIN
                 else "/home/pyrho/.local/facteur-tooling/node_modules"))

MAIL = "Logic/Mail.lua"
DEBUG = "Logic/Debug.lua"

GATE = ('            if type(item) == "table" and Mail:IsConjured(item) then')
NO_NAME = '    if type(name) ~= "string" or name == "" then return nil end'
ALL_REFUSED = ('            attempt.result = "nothing attached: " .. conjuredWhy\n'
               '            -- The caller prints the returned sentence; saying it here too would\n'
               '            -- read as two refusals for one press.\n'
               '            return false, conjuredWhy')
SESSION = '        local conjuredSession = tonumber(ns.Mail and ns.Mail.conjuredRefused) or 0'

# The check names block [29] prints (a substring of the FAIL line is enough).
NORMAL_MAILS = "[29] ...the normal stack in the same batch still mails"
SENTENCE = "[29] ...and chat says the refusal sentence at press time"
NIL_MAILS = "[29] a nil-flag item (no name to prove) still mails"
DEBUG_COUNT = "[29] /fac debug counts the session's conjured refusals (1)"
REFUSED = "[29] an all-conjured delivery is refused with the sentence"
PAGE = "[29] ...nothing is attached and the mail page was not written"

# (tag, what, file, old, new, needles that must appear in FAIL lines)
MUTANTS = [
    ("MA", "the gate never fires: a conjured stack rides the mail", MAIL, GATE,
     '            if false and type(item) == "table" and Mail:IsConjured(item) then',
     (NORMAL_MAILS, SENTENCE)),
    ("MB", "an unreadable name counts as conjured (over-refusal)", MAIL, NO_NAME,
     '    if type(name) ~= "string" or name == "" then return true end',
     (NIL_MAILS,)),
    ("MC", "/fac debug always reads 0 conjured refusals this session", DEBUG, SESSION,
     '        local conjuredSession = 0', (DEBUG_COUNT,)),
    ("MD", "an all-conjured delivery falls through instead of refusing", MAIL,
     ALL_REFUSED, '            attempt.result = "nothing attached: " .. conjuredWhy',
     (REFUSED, PAGE)),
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
