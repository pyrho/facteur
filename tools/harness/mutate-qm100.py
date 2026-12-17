#!/usr/bin/env python3
"""mutate-qm100.py -- prove the "never send back" ledger, once around the loop.

QM-100: an item the bank alt mailed to Y must stay on Y. Two mechanisms:
Mail.lua writes `ns.db.sent[itemID]` when MAIL_SEND_SUCCESS says the letter really
left, and Judge answers `keep` / "Sent here by ..." for that id before any
automatic route (and refuses to let the floor/cap surplus sink back to the sender).
Each mutant is ONE literal replacement in a copy of src; the suite that owns the
behaviour (mailmoney) must print a real `FAIL  <check name>` line naming the check
below.

  QA  the letter is recorded at STASH time, not on success  -> a send that never
      happened leaves a record ([14] "a letter that was never sent writes nothing")
  QB  the ledger is ignored (SentHere always nil)           -> the row bounces again ([13])
  QC  `from` is stored as the receiver                      -> the reason names the wrong toon ([13])
  QD  the expiry is dropped (a record never ages out)       -> the 31-day row still keeps ([15])
  QE  the floor's surplus sinks to the bank alt anyway      -> the surplus goes home ([17])

Run:  python tools/harness/mutate-qm100.py [tag ...]
CAUGHT   = the run printed a real `FAIL  ` line naming the expected check.
SURVIVED = PASS lines and no FAIL naming it.
INVALID  = the suite never ran, or it stopped before its own end-of-suite
           summary (a truncated run -- mutguard.py), or the pattern is not in
           the file EXACTLY ONCE. An unappliable mutant is a RED (the sweep
           fails on invalid > 0), never a skip.
-- anchors: Logic/Mail.lua: Mail
-- anchors: Logic/Judge.lua: Judge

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
MUT = os.path.join(os.environ.get("QM_MUT", REPO + "/scratch/qm-mut-qm100"), "qm100")
NODE = os.environ.get("QM_NODE", "C:/Users/black/AppData/Local/hermes/tools/node-26.12.1-win32-x64/node.exe")
NODE_PATH = os.environ.get("QM_NODE_MODULES", "C:/Users/black/.local/facteur-tooling/node_modules")

MAIL = "Logic/Mail.lua"
JUDGE = "Logic/Judge.lua"

# The literal each mutant replaces (must occur exactly once in its file).
STASH_WRITE = "    Mail.sentStash = { at = Epoch(), items = items }\n    return #items"
SENT_READ = "    local ok, rec = pcall(mail.Sent, mail, id)\n    if ok and type(rec) == \"table\" then return rec end"
FRESH = "    return (now - at) <= Mail.SENT_MAX_AGE"
FROM_ROW = "        book[id] = { to = to, from = from, at = now, count = total[id] }"
# QM-205: QM-199 (fa39480) deleted the floor pass that owned `local sink = ...`.
# The same rule -- the bank alt that mailed the item here is NOT where its
# surplus goes back to -- now lives as the `sentBy` branch of
# Judge:ApplyKeepCounts, so the mutant removes THAT branch. Named failure
# unchanged.
SINK = "            elseif sentBy and not capOwn then"

MUTANTS = [
    ("QA", "the letter is recorded at STASH time, not on success", MAIL, STASH_WRITE,
     "    Mail.sentStash = { at = Epoch(), items = items }\n"
     "    do\n"
     "        local box = rawget(_G, \"SendMailNameEditBox\")\n"
     "        local who = (type(box) == \"table\" and box.GetText) and box:GetText() or nil\n"
     "        Mail:RecordSent(who, ns.PlayerName(), Epoch())\n"
     "    end\n"
     "    return #items",
     "[14] a letter that was never sent writes nothing"),
    ("QB", "the ledger is ignored: the ping-pong returns", JUDGE, SENT_READ,
     "    local ok, rec = pcall(mail.Sent, mail, id)\n"
     "    if false and ok and type(rec) == \"table\" then return rec end",
     "[13] on Brinwen the sent row is keep / 'Sent here by Amelia'"),
    ("QC", "`from` is stored as the receiver", MAIL, FROM_ROW,
     "        book[id] = { to = to, from = to, at = now, count = total[id] }",
     "[13] a successful send records to / from / count / stamp"),
    ("QD", "the expiry is dropped: a record never ages out", MAIL, FRESH,
     "    return true",
     "[15] a 31-day-old record is ignored"),
    ("QE", "the floor's surplus sinks to the bank alt anyway", JUDGE, SINK,
     "            elseif false then   -- MUTANT QE: the surplus sinks to the sender",
     # QM-205: mailmoney renumbered this block when QM-200/204 added checks above
     # it -- [17] became [18] and the sentence changed with it. The FAIL is the
     # same measurement ("nothing goes back to the sender"), so track the label.
     "[18] after: the sent stack keeps the lot, nothing goes back"),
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
    for tag, what, rel, old, new, needle in MUTANTS:
        if only and tag not in only:
            continue
        total += 1
        root = fresh_copy(tag)
        if not apply(root, rel, old, new):
            print("INVALID  %-3s APPLY FAILED: %r is not in %s exactly once" % (tag, old[:60], rel))
            invalid += 1
            continue
        out = run_node(root, "mailmoney.lua")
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
