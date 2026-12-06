#!/usr/bin/env python3
"""mutate-qm131.py -- prove a record can learn its name late and be closed by it.

QM-131: an owned-auction row can carry no itemLink, and C_Item.GetItemInfo
answers nil for an item the client has not cached, so the record was created
with `name = nil` -- and Attach() only matches records that HAVE a name, so a
nameless post could never be closed by the sale/expiry line or the mail invoice;
only the clock inference reached it. The player's first real post read `?` in
the Dump. Each mutant is ONE literal replacement in a copy of src; marketposts
must print a real `FAIL  <check name>` line naming the check below.

  MA  the name retry never runs on an owned read
  MB  the early-evidence queue is never replayed
  MC  the replay ignores the record's creation-time floor
  MD  one piece of evidence closes TWO records
  ME  the item-data load request fires on every read, not once per id
  MF  `unnamed` reports 0, so a stuck record is invisible in the Dump

Run:  python tools/harness/mutate-qm131.py [tag ...]
CAUGHT   = the run printed a real `FAIL  ` line naming the expected check.
SURVIVED = PASS lines and no FAIL naming it.
INVALID  = the suite never ran (no PASS/FAIL), or the pattern is not in the file
           EXACTLY ONCE. An unappliable mutant is a RED (the sweep fails on
           invalid > 0), never a skip.
-- anchors: Logic/Market.lua: Market.RetryNames
-- anchors: Logic/Market.lua: Market.Replay
-- anchors: Logic/Market.lua: Market.AskLoad
-- anchors: Logic/Market.lua: Market.PostsStatus
"""
import os
import shutil
import subprocess
import sys

REPO = os.environ.get("QM_REPO", "C:/Users/black/wow-addons/quartermaster")
HARNESS = os.environ.get("QM_HARNESS", REPO + "/tools/harness")
SRC = os.environ.get("QM_SRC", REPO + "/src/Facteur")
MUT = os.path.join(os.environ.get("QM_MUT", REPO + "/scratch/qm-mut-qm131"), "qm131")
NODE = "C:/Users/black/AppData/Local/hermes/tools/node-26.12.1-win32-x64/node.exe"
NODE_PATH = "C:/Users/black/.local/facteur-tooling/node_modules"

MARKET = "Logic/Market.lua"

# The literals. Each must occur exactly once in its file.
READ_RETRY = ("    RetryNames()\n"
              "    PrunePosts(m, now)")
REPLAY_CALL = "    if learned > 0 then Replay() end"
FLOOR = "if et >= (tonumber(rec.t) or 0) - K.floor then"
ONE_RECORD = ("                    hit = true\n"
              "                    if et >= (tonumber(rec.t) or 0) - K.floor then\n"
              "                        used[j] = true\n"
              "                        if Apply(rec, { kind = ev.kind, src = ev.src, t = ev.t }, et) then\n"
              "                            applied = applied + 1\n"
              "                        end\n"
              "                    end\n"
              "                    break")
ASK_ONCE = "    if not id or state.loaded[id] then return false end"
UNNAMED = "unnamed = unnamed + 1"

# (tag, what, file, old, new, needle that must appear in a FAIL line)
MUTANTS = [
    ("MA", "the name retry never runs on an owned read", MARKET, READ_RETRY,
     "    PrunePosts(m, now)",
     "[13] (a) the next owned read fills the name in"),
    ("MB", "the early-evidence queue is never replayed", MARKET, REPLAY_CALL,
     "    -- replay disabled by the mutant",
     "[13] (b) the queued sale closes the record once its name lands"),
    ("MC", "the replay ignores the record's creation-time floor", MARKET, FLOOR,
     "if true then",
     "[13] (c) evidence older than the record's creation minus 60 s is DROPPED"),
    ("MD", "one piece of evidence closes TWO records", MARKET, ONE_RECORD,
     "                    hit = true\n"
     "                    if et >= (tonumber(rec.t) or 0) - K.floor then\n"
     "                        if Apply(rec, { kind = ev.kind, src = ev.src, t = ev.t }, et) then\n"
     "                            applied = applied + 1\n"
     "                        end\n"
     "                    end",
     "[13] (e) two open records of one item: ONE sale line closes exactly one"),
    ("ME", "the load request fires on every read, not once per item id", MARKET, ASK_ONCE,
     "    if not id then return false end",
     "[13] (g) RequestLoadItemDataByID is asked ONCE per item id"),
    ("MF", "`unnamed` reports 0, so a stuck record is invisible", MARKET, UNNAMED,
     "unnamed = unnamed + 0",
     "[13] (f) a record that stays nameless is reported as unnamed=1"),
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
    return proc.stdout + proc.stderr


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
        out = run_node(root, "marketposts.lua")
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
