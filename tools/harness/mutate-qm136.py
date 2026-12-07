#!/usr/bin/env python3
"""mutate-qm136.py -- prove the own-auction log reads the owned row's `status`.

QM-136: C_AuctionHouse.GetOwnedAuctions() rows carry `status`
(Enum.AuctionStatus.Active = 0, Sold = 1 on 16001), and the log never read it.
A sold auction was logged `expired`/`inferred` -- or left open -- while the
client had said `Sold` on every read. Each mutant is ONE literal replacement in
a copy of src; marketposts must print a real `FAIL  <check name>` line naming
the check below.

  MA  the status field is never read
  MB  a Sold status is recorded as `expired`
  MC  a Sold sighting overwrites a PROVEN chat outcome
  MD  a Sold sighting never upgrades an inferred close
  ME  an absent record downgrades `sold` to the clock inference
  MF  the issecretvalue guard is gone, so a secret status throws on the read

Run:  python tools/harness/mutate-qm136.py [tag ...]
CAUGHT   = the run printed a real `FAIL  ` line naming the expected check.
SURVIVED = PASS lines and no FAIL naming it.
INVALID  = the suite never ran (no PASS/FAIL), or the pattern is not in the file
           EXACTLY ONCE. An unappliable mutant is a RED (the sweep fails on
           invalid > 0), never a skip.
-- anchors: Logic/Market.lua: SoldStatus, StatusOf, Apply, CloseOne, ReadOwned
"""
import os
import shutil
import subprocess
import sys

REPO = os.environ.get("QM_REPO", "C:/Users/black/wow-addons/quartermaster")
HARNESS = os.environ.get("QM_HARNESS", REPO + "/tools/harness")
SRC = os.environ.get("QM_SRC", REPO + "/src/Facteur")
MUT = os.path.join(os.environ.get("QM_MUT", REPO + "/scratch/qm-mut-qm136"), "qm136")
NODE = os.environ.get("QM_NODE", "C:/Users/black/AppData/Local/hermes/tools/node-26.12.1-win32-x64/node.exe")
NODE_PATH = os.environ.get("QM_NODE_MODULES", "C:/Users/black/.local/facteur-tooling/node_modules")

MARKET = "Logic/Market.lua"

# The literals. Each must occur exactly once in its file.
STATUS_READ = "                local status = StatusOf(a)"
SOLD_CLOSES = 'Apply(trec, { kind = "sold", src = "status", t = now }, now)'
UPGRADE = 'if src == "status" and rec.outSrc == "inferred" then'
CLOSE_ONE = ("    if rec.outcome ~= nil and rec.outSrc ~= \"inferred\" then return end\n"
             "    local ev\n"
             "    local t = state.cancelled[id]\n"
             "    if t then ev = { kind = \"cancelled\", src = \"event\", t = t } end\n"
             "    if not ev then ev = rec.ev end\n"
             "    -- QM-136: the last sighting's status is below a cancel (which names the id)\n"
             "    -- and below a chat line/invoice (which name the ending), above the clock.\n"
             "    -- A record that left the list after showing Sold has already been closed\n"
             "    -- by ReadOwned; this covers one carried over from an older build.\n"
             "    if not ev and rec.status and rec.status == SoldStatus() then\n"
             "        ev = { kind = \"sold\", src = \"status\", t = now }\n"
             "    end\n"
             "    Apply(rec, ev, now)")
STATUS_OF = ("    local v = rawget(a, \"status\")\n"
             "    if Secret(v) then return nil end\n"
             "    local n = tonumber(v)")

# (tag, what, file, old, new, needle that must appear in a FAIL line)
MUTANTS = [
    ("MA", "the status field is never read", MARKET, STATUS_READ,
     "                local status = nil",
     "[14] (a) a Sold sighting closes it sold/status at that second"),
    ("MB", "a Sold status is recorded as `expired`", MARKET, SOLD_CLOSES,
     'Apply(trec, { kind = "expired", src = "status", t = now }, now)',
     "[14] (a) a Sold sighting closes it sold/status at that second"),
    ("MC", "a Sold sighting overwrites a proven chat outcome", MARKET, UPGRADE,
     'if src == "status" then',
     "[14] (e) a Sold sighting never overwrites a proven chat outcome"),
    ("MD", "a Sold sighting never upgrades an inferred close", MARKET, UPGRADE,
     'if false and src == "status" and rec.outSrc == "inferred" then',
     "[14] (e) a Sold sighting UPGRADES the inferred expiry to sold/status"),
    ("ME", "an absent record downgrades sold to the clock inference", MARKET, CLOSE_ONE,
     ("    local ev = nil\n"
      "    rec.outcome, rec.outSrc, rec.outT = nil, nil, nil\n"
      "    Apply(rec, ev, now)"),
     "[14] (c) a record seen Sold then ABSENT stays sold/status"),
    ("MF", "a secret status throws on the read (no issecretvalue guard)", MARKET, STATUS_OF,
     ("    local v = rawget(a, \"status\")\n"
      "    local n = v and (v + 0)"),
     "[14] (f) a SECRET status is unknown -- the read survives it"),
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
