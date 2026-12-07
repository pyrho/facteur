#!/usr/bin/env python3
"""mutate-qm126.py -- prove the own-auction log's rules.

QM-126, Logic/Market.lua: Facteur records every auction this account posts (a
diff over C_AuctionHouse.GetOwnedAuctions), classifies how each one ended
(cancel event, sold chat line, mailbox invoice, else a stated inference) and
keeps the market state at post time from QM-125's recorder.

  MA  same-id-twice       the snapshot is ignored, so every read records the
                          same auctionID again
  MB  trust-the-payload   AUCTION_HOUSE_AUCTION_CREATED's auction id is written
                          as a record instead of only triggering a read
  MC  gone-means-sold     an auction with no readable timeLeftSeconds is called
                          `sold` with no evidence
  MD  overwrite-proven    a later decision overwrites a proven outcome (an
                          inferred expiry becomes a sale on a chat line)
  ME  ahead-includes-own  the units already listed below the price include the
                          player's OWN lots
  MF  unescaped-pattern   the chat line's format is turned into a pattern
                          without escaping its magic characters
  MG  flag-ignored        the recorder flag is ignored: a switched-off recorder
                          still registers its events
  MH  zero-seconds        a nil timeLeftSeconds is folded into the band table
                          as 0

Run:  python tools/harness/mutate-qm126.py
CAUGHT   = the run printed a real `FAIL  ` line naming the expected check.
SURVIVED = PASS lines and no FAIL naming it.
INVALID  = the suite never ran (no PASS/FAIL), or the pattern was gone.
Exit 0 only when every mutant is CAUGHT (caught == 8, survived == 0, invalid == 0).

-- anchors: Logic/Market.lua: ReadOwned, OnEvent, Classify, Apply, ChatPattern, Enabled, Ctx, NewPost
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
MUT = winpath(os.environ.get("QM_MUT", REPO + "/scratch/qm-mut-qm126"))
NODE = os.environ.get("QM_NODE", "C:/Users/black/AppData/Local/hermes/tools/node-26.12.1-win32-x64/node.exe")
NODE_PATH = os.environ.get("QM_NODE_MODULES", "C:/Users/black/.local/facteur-tooling/node_modules")

MARKET = "Logic/Market.lua"
SUITE = "marketposts.lua"

SNAPSHOT_READ = "                local s = snap.ids[id]\n"
NEW_POST_GUARD = "                if not first and type(s) ~= \"table\" and not byId[id] then\n"
CREATE_BRANCH = ("    elseif event == \"OWNED_AUCTIONS_UPDATED\" or event == \"AUCTION_HOUSE_AUCTION_CREATED\" then\n")
NO_SECS = "    if not secs then return \"gone\", \"inferred\", now end\n"
UPGRADE = "    if rec.outcome == \"gone\" and rec.outSrc == \"inferred\" and src ~= \"inferred\" then\n"
AHEAD = "                    if (l[5] or 0) == 0 and l[1] < unit then ahead = ahead + (l[2] or 0) end\n"
PLAIN_CHAR = "        elseif c:match(\"%w\") or c == \" \" then\n"
ENABLED_TAIL = "    return type(flags) == \"table\" and flags.recorder == true\nend\n"
BAND_FOLD = "                if band and secs then\n"

MUTANTS = [
    ("MA-same-id-twice", [
        (MARKET, SNAPSHOT_READ, "                local s = nil   -- MUTANT MA: the snapshot is never read\n"),
        (MARKET, NEW_POST_GUARD, "                if not first then   -- MUTANT MA: no post index either\n"),
    ], [(SUITE, "[2] reading the same id three times keeps ONE record")]),
    ("MB-trust-the-payload", [
        (MARKET, CREATE_BRANCH,
         "    elseif event == \"AUCTION_HOUSE_AUCTION_CREATED\" and tonumber(a1) then\n"
         "        local mm = MarketNew()   -- MUTANT MB: the event payload IS the record\n"
         "        if mm and M.Enabled() then\n"
         "            local ll = PostsNew(mm)\n"
         "            ll[#ll + 1] = { id = tonumber(a1), char = Toon(), item = 0, t = Epoch(), seenT = Epoch() }\n"
         "        end\n"
         + CREATE_BRANCH),
    ], [(SUITE, "[2] AUCTION_HOUSE_AUCTION_CREATED alone records NOTHING")]),
    ("MC-gone-means-sold", [
        (MARKET, NO_SECS, "    if not secs then return \"sold\", \"inferred\", now end   -- MUTANT MC\n"),
    ], [(SUITE, "[4] no timeLeftSeconds at all -> gone/inferred")]),
    ("MD-overwrite-proven", [
        (MARKET, UPGRADE, "    if true then   -- MUTANT MD: any later decision overwrites\n"),
    ], [(SUITE, "[4] an inferred expiry is never downgraded by a later sale line")]),
    ("ME-ahead-includes-own", [
        (MARKET, AHEAD, "                    if l[1] < unit then ahead = ahead + (l[2] or 0) end   -- MUTANT ME\n"),
    ], [(SUITE, "[1] ctx.ahead counts the units strictly cheaper")]),
    ("MF-unescaped-pattern", [
        (MARKET, PLAIN_CHAR, "        elseif true then   -- MUTANT MF: nothing is escaped\n"),
    ], [(SUITE, "[5] the pattern escapes an awkward format string")]),
    ("MG-flag-ignored", [
        (MARKET, ENABLED_TAIL, "    return true   -- MUTANT MG: the flag is ignored\nend\n"),
    ], [(SUITE, "[10] flag off: no event at all is registered")]),
    ("MH-zero-seconds", [
        (MARKET, BAND_FOLD,
         "                secs = secs or 0   -- MUTANT MH: unknown seconds become 0\n"
         + BAND_FOLD),
    ], [(SUITE, "[6] a nil timeLeftSeconds adds NOTHING to the band table")]),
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
