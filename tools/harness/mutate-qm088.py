#!/usr/bin/env python3
"""mutate-qm088.py -- prove the open-state fold default and the mailbox binding.

QM-088, two player rules in UI/Main.lua:

  A. every OPEN folds every header except LOOK, derived from the model's own
     section keys (so a section added later folds too), reset on SHOW;
  B. the window follows the mailbox session however it was opened -- bound while
     shown with a mailbox, taken down by MAIL_CLOSED, and by the movement net
     when the client drops the mailbox without firing it.

Each mutant restores one of the defects the card names, and ux1.lua (which owns
the window's show/hide behaviour) must FAIL by name.

  MA  default-all-expanded again (nothing folds on open)
  MB  LOOK collapsed by default too
  MC  hide gated on mailAutoOpened (the shipped behaviour -- the reported bug)
  MD  hide a window that was never bound (opened in the field)
  ME  the movement net closes while MailFrame is still shown
  MF  the reset lives on BUILD, not on SHOW (a reopen keeps the session's folds)

Run:  python tools/harness/mutate-qm088.py
CAUGHT   = the run printed a real `FAIL  ` line naming the expected check.
SURVIVED = PASS lines and no FAIL.
INVALID  = the suite never ran (no PASS/FAIL), or the pattern was gone.
-- anchors: UI/Main.lua: ResetFolds, ApplyPendingFolds, EndMailboxSession, mailboxBound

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
MUT = os.environ.get("QM_MUT", REPO + "/scratch/qm-mut-qm088")
NODE = os.environ.get("QM_NODE", "C:/Users/black/AppData/Local/hermes/tools/node-26.12.1-win32-x64/node.exe")
NODE_PATH = os.environ.get("QM_NODE_MODULES", "C:/Users/black/.local/facteur-tooling/node_modules")

MAIN = "UI/Main.lua"
SUITE = "ux1.lua"

OPEN_STATE = "[11] on open: every header folded except LOOK"
NEVER_BOUND = "[11] ...and MAIL_CLOSED leaves it alone (never bound)"
PLAYER_CLOSED = "[11] MAIL_CLOSED closes a window the PLAYER opened"
MOVING_OPEN = "[11] movement with the mailbox still open keeps the window"
RESET_ON_SHOW = "[11] the next open is folded again (reset on SHOW, not on build)"

# (tag, [(file, old, new), ...], [(suite, needle-that-must-appear-in-a-FAIL), ...])
MUTANTS = [
    ("MA-default-all-expanded", [
        (MAIN,
         '        if s.key ~= "look" then collapsed[s.key] = true end\n',
         '        if false then collapsed[s.key] = true end   -- MUTANT MA\n'),
    ], [(SUITE, OPEN_STATE)]),
    ("MB-look-collapsed-too", [
        (MAIN,
         '        if s.key ~= "look" then collapsed[s.key] = true end\n',
         '        if true then collapsed[s.key] = true end    -- MUTANT MB\n'),
    ], [(SUITE, OPEN_STATE)]),
    ("MC-hide-gated-on-mailAutoOpened", [
        (MAIN,
         '    if event == "MAIL_CLOSED" then\n        EndMailboxSession(false)\n',
         '    if event == "MAIL_CLOSED" then\n        if mailAutoOpened then EndMailboxSession(false) end   -- MUTANT MC\n'),
    ], [(SUITE, PLAYER_CLOSED)]),
    ("MD-hide-a-never-bound-window", [
        (MAIN,
         '    if not mailboxBound then return false end\n',
         '    if false then return false end    -- MUTANT MD: bound is not asked\n'),
    ], [(SUITE, NEVER_BOUND)]),
    ("ME-movement-ignores-a-live-mailbox", [
        (MAIN,
         '        EndMailboxSession(true)\n',
         '        EndMailboxSession(false)    -- MUTANT ME: does not re-ask the frame\n'),
    ], [(SUITE, MOVING_OPEN)]),
    ("MF-reset-on-build-not-on-show", [
        (MAIN,
         '        foldsPending = true\n        mailboxBound = MailboxOpen()\n',
         '        mailboxBound = MailboxOpen()    -- MUTANT MF: no reset on an open\n'),
        (MAIN,
         '    frame:Hide()\n    ns.EscClose("FacteurFrame")\n',
         '    foldsPending = true    -- MUTANT MF: the build is the only reset\n    frame:Hide()\n    ns.EscClose("FacteurFrame")\n'),
    ], [(SUITE, RESET_ON_SHOW)]),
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
                print("INVALID  %-34s pattern gone from %s" % (tag, rel))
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
                print("INVALID  %-34s %-10s suite did not run" % (tag, suite))
                for l in run_error[:1]:
                    print("         " + l[:170])
                invalid += 1
            elif named:
                print("CAUGHT   %-34s %-10s %d PASS / %d FAIL -- %s"
                      % (tag, suite, len(passes), len(fails), named[0][:110]))
                caught += 1
            else:
                print("SURVIVED %-34s %-10s %d PASS / %d FAIL (no FAIL naming %r)"
                      % (tag, suite, len(passes), len(fails), needle))
                if fails:
                    print("         " + fails[0][:170])
                survived += 1
    total = len(MUTANTS)
    print("\ncaught=%d survived=%d invalid=%d of %d" % (caught, survived, invalid, total))
    return 0 if (caught == total and survived == 0 and invalid == 0) else 1


if __name__ == "__main__":
    sys.exit(main())
