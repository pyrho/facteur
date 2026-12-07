#!/usr/bin/env python3
"""mutate-qm125.py -- prove the auction-house scan recorder's rules.

QM-125, Logic/Market.lua + Logic/Syndicator.lua: Facteur listens to the full
scan Auctionator requests, reads it under a frame budget, and stores ONE compact
record per scan per house. It never asks for a scan, never posts, never buys.

  MA  call-the-request     after installing the post-hook the recorder calls
                           the client's scan request itself (guardrail + [1])
  MB  read-first-event     the recorder reads on the FIRST update event, so a
                           scan the server is still growing is stored at 1024
  MC  no-ladder-cut        the 1.5x minimum cut is dropped from the ladder
  MD  unweighted-median    the median becomes a listing count, not unit-weighted
  ME  no-cancel-on-close   AUCTION_HOUSE_CLOSED no longer cancels the run, so a
                           scan that was interrupted gets stored
  MF  no-bytes-cap         the byte budget is not applied after a commit
  MG  nil-owner-throws     the owner hash is taken with string.len, so an auction
                           with no owner name aborts the scan
  MH  flag-ignored         the RECORDING half of the request ignores the flag
  MI  secret-not-skipped   a secret-valued auction is no longer skipped

Run:  python tools/harness/mutate-qm125.py
CAUGHT   = the run printed a real `FAIL  ` line naming the expected check.
SURVIVED = PASS lines and no FAIL naming it.
INVALID  = the suite never ran (no PASS/FAIL), or the pattern was gone.
Exit 0 only when every mutant is CAUGHT (caught == 9, survived == 0, invalid == 0).

-- anchors: Logic/Market.lua: Install, Update, Ladder, Aggregate, OnEvent,
            Prune, ReadOne, OnRequested, Secret (read in ReadOne)
"""
import os
import shutil
import subprocess
import sys


def winpath(p):
    """A native exe cannot open an MSYS /c/... path (the sweep exports QM_MUT
    as one): convert a leading /x/ to X:/ before any node/bash hand-off."""
    p = str(p)
    if len(p) >= 3 and p[0] == "/" and p[2] == "/":
        return p[1].upper() + ":" + p[2:]
    return p


REPO = winpath(os.environ.get("QM_REPO", "C:/Users/black/wow-addons/quartermaster"))
HARNESS = winpath(os.environ.get("QM_HARNESS", REPO + "/tools/harness"))
SRC = winpath(os.environ.get("QM_SRC", REPO + "/src/Facteur"))
MUT = winpath(os.environ.get("QM_MUT", REPO + "/scratch/qm-mut-qm125"))
NODE = os.environ.get("QM_NODE", "C:/Users/black/AppData/Local/hermes/tools/node-26.12.1-win32-x64/node.exe")
NODE_PATH = os.environ.get("QM_NODE_MODULES", "C:/Users/black/.local/facteur-tooling/node_modules")

MARKET = "Logic/Market.lua"
SUITE = "market.lua"

# The exact lines each mutant replaces. apply() refuses unless the old text
# occurs exactly once, so a rewrite that moves the code reads INVALID, never a
# silent pass.
HOOK_TAIL = (
    '    local ok = pcall(hook, ah, "ReplicateItems", OnRequested)\n'
    '    state.hook = ok and true or false\n'
)
UPDATE_ARM = "    s.count = count\n    Arm(s)\nend\n"
LADDER_CUT = "        if u[k] > cap or #lots >= K.ladderMax then break end\n"
MEDIAN = "        if not median and cum * 2 >= units then median = u[k] end\n"
CLOSE_CANCEL = '        Abort(state.session, "the auction house closed")\n'
BYTES_CAP = "    if total <= K.bytes then return total end\n"
OWNER_HASH = "        o[k] = Hash16(owner)\n"
ONREQUESTED = 'local function OnRequested()\n    ScanBegin()\n    if not M.Enabled() then return end\n'
SECRET_GUARD = (
    "    if Secret(count) or Secret(buyout) or Secret(itemID) or Secret(owner) then\n"
)

MUTANTS = [
    ("MA-call-the-request", [
        (MARKET, HOOK_TAIL,
         HOOK_TAIL + "    pcall(function() ah.ReplicateItems() end)   -- MUTANT MA: the recorder asks for a scan\n"),
    ], [(SUITE, "[1] the recorder never calls the client's scan request")]),
    ("MB-read-first-event", [
        (MARKET, UPDATE_ARM,
         "    s.count = count\n    Check(s)   -- MUTANT MB: the first batch is read at once\nend\n"),
    ], [(SUITE, "[2] the session is waiting, not reading, on the first batch")]),
    ("MC-no-ladder-cut", [
        (MARKET, LADDER_CUT,
         "        if #lots >= K.ladderMax then break end   -- MUTANT MC: no 1.5x cut\n"),
    ], [(SUITE, "[3] the watchlist ladder is cut at 1.5x")]),
    ("MD-unweighted-median", [
        (MARKET, MEDIAN,
         "        if not median and i * 2 >= n then median = u[k] end   -- MUTANT MD\n"),
    ], [(SUITE, "[3] min / n / units / weighted median / depth-5")]),
    ("ME-no-cancel-on-close", [
        (MARKET, CLOSE_CANCEL, "        -- MUTANT ME: no cancel on close\n"),
    ], [(SUITE, "[6] AUCTION_HOUSE_CLOSED cancels the run with NOTHING stored")]),
    ("MF-no-bytes-cap", [
        (MARKET, BYTES_CAP,
         "    if true then return total end   -- MUTANT MF: the bytes cap is not applied\n"),
    ], [(SUITE, "[9] the bytes cap is enforced after a commit")]),
    ("MG-nil-owner-throws", [
        (MARKET, OWNER_HASH,
         "        o[k] = string.len(owner)   -- MUTANT MG: a nil owner throws\n"),
    ], [(SUITE, "[3] one record stored")]),
    ("MH-flag-ignored", [
        (MARKET, ONREQUESTED,
         "local function OnRequested()\n    ScanBegin()\n"
         "    -- MUTANT MH: the recording half ignores the flag\n"),
    ], [(SUITE, "[7] turning it off makes the installed hook store nothing")]),
    ("MI-secret-not-skipped", [
        (MARKET, SECRET_GUARD,
         "    if false then   -- MUTANT MI: the secret guard is gone\n"),
    ], [(SUITE, "[5] a secret-valued auction is counted as secret")]),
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
    return proc.stdout + proc.stderr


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
                print("INVALID  %-34s %-14s suite did not run" % (tag, suite))
                for l in run_error[:1]:
                    print("         " + l[:170])
                invalid += 1
            elif named:
                print("CAUGHT   %-34s %-14s %d PASS / %d FAIL -- %s"
                      % (tag, suite, len(passes), len(fails), named[0][:110]))
                caught += 1
            else:
                print("SURVIVED %-34s %-14s %d PASS / %d FAIL (no FAIL naming %r)"
                      % (tag, suite, len(passes), len(fails), needle))
                if fails:
                    print("         " + fails[0][:170])
                survived += 1
    total = len(MUTANTS)
    print("\ncaught=%d survived=%d invalid=%d of %d" % (caught, survived, invalid, total))
    return 0 if (caught == total and survived == 0 and invalid == 0) else 1


if __name__ == "__main__":
    sys.exit(main())
