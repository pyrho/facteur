#!/usr/bin/env python3
"""mutate-qm200.py -- a `keep` override must not block the per-toon floor's surplus.

Field case (Brinwen, 0.29.33): 20 + 12 Mageweave Bandage (8544) against her own
STOCK floor of 20, `keep` override on the item because the automatic verdict was
`vendor` -- nothing mailed. The rule this card adds: a `keep` call is a ROUTE
veto, the toon's floor is the QUANTITY, so both apply and the surplus ships.

Two defects would put the old answer back (both in tools/harness/mailmoney.lua):

  exempt       the new exemption is dropped -- `SkipReason` answers "override"
               for every classified row again, so the floor never caps it
               -> "[55] floor 20 + 32 held: the straddling stack mails 12 and
                  keeps 20"
  nofloorgate  the CONTROL: the exemption is lifted for every `keep` call, with
               or without a floor. The player's keep-without-floor case then
               stops being a skipped row (it is not capped either -- there is no
               floor to cap it with), so only the pass's own counter can see it
               -> "[54] ...the cap pass still leaves that row alone (it is a
                  skipped row)"

Run:  python3 tools/harness/mutate-qm200.py
CAUGHT   = a real `FAIL  <check name>` line naming the check above.
SURVIVED = PASS lines and no FAIL naming it.
INVALID  = a pattern is not in the file EXACTLY ONCE, or the suite did not run.
           An unappliable mutant is a RED, never a skip.
-- anchors: Logic/Judge.lua: SkipReason, PlayerOverride, ApplyKeepCounts, CapSentence
-- suite:   mailmoney.lua (plus ux2.lua for the menu label, pinned separately)
"""
import os, shutil, subprocess, tempfile

REPO = os.environ.get("QM_REPO", os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__)))))
HARNESS = os.environ.get("QM_HARNESS", REPO + "/tools/harness")
SRC = os.environ.get("QM_SRC", REPO + "/src/Facteur")
NODE = os.environ.get("QM_NODE", "node")
NODE_PATH = os.environ.get("QM_NODE_MODULES", os.path.expanduser("~/.local/facteur-tooling/node_modules"))

JUDGE = "/Logic/Judge.lua"

EXEMPT_OLD = "        if not (ov.verdict == \"keep\" and own and own[tonumber(entry.itemID)]) then"

EXEMPT_NEW = "        if true then"

NOFLOORGATE_NEW = "        if ov.verdict ~= \"keep\" then"

MUTANTS = [
    ("exempt", EXEMPT_OLD, EXEMPT_NEW,
     "[55] floor 20 + 32 held: the straddling stack mails 12 and keeps 20"),
    ("nofloorgate", EXEMPT_OLD, NOFLOORGATE_NEW,
     "[54] ...the cap pass still leaves that row alone (it is a skipped row)"),
]


def run(src):
    env = dict(os.environ, NODE_PATH=NODE_PATH)
    p = subprocess.run([NODE, HARNESS + "/run.js", src, HARNESS + "/harness.lua",
                        HARNESS + "/mailmoney.lua"],
                       cwd=HARNESS, env=env, capture_output=True, text=True, timeout=300)
    out = p.stdout + p.stderr
    return ([x for x in out.splitlines() if x.startswith("PASS")],
            [x for x in out.splitlines() if x.startswith("FAIL")], out)


def main():
    tmp = tempfile.mkdtemp(prefix="mut-qm200-")
    try:
        base = tmp + "/base"
        shutil.copytree(SRC, base)
        passes, fails, out = run(base)
        print("baseline: %d PASS / %d FAIL" % (len(passes), len(fails)))
        if not passes or fails or "RUN error" in out:
            print("BASELINE IS NOT GREEN -- refusing to score mutants")
            return 2
        caught = survived = invalid = 0
        for name, old, new, needle in MUTANTS:
            dst = tmp + "/" + name
            shutil.copytree(SRC, dst)
            path = dst + JUDGE
            text = open(path, encoding="utf-8").read()
            if text.count(old) != 1:
                print("INVALID %s: needle count=%d" % (name, text.count(old)))
                invalid += 1
                continue
            open(path, "w", encoding="utf-8").write(text.replace(old, new, 1))
            ps, fs, result = run(dst)
            hit = next((line for line in fs if needle in line), None)
            if hit:
                print("CAUGHT %s: %s" % (name, hit))
                caught += 1
            elif not ps:
                print("INVALID %s: the suite did not RUN (%s)" % (name, result.strip()[-160:]))
                invalid += 1
            else:
                print("SURVIVED %s: named failure missing (%d PASS / %d FAIL)"
                      % (name, len(ps), len(fs)))
                survived += 1
        print("caught=%d survived=%d invalid=%d of %d"
              % (caught, survived, invalid, len(MUTANTS)))
        return 0 if caught == len(MUTANTS) and (survived + invalid) == 0 else 1
    finally:
        shutil.rmtree(tmp)


if __name__ == "__main__":
    raise SystemExit(main())
