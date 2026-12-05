#!/usr/bin/env python3
"""fielderrors-mutants.py -- prove fielderrors.py's self-test can FAIL.

Applies each mutation to a COPY of fielderrors.py and demands that `--selftest` goes red. A mutant that
cannot be applied is INVALID and fails the run (an anchor that moved is a hole, never a pass); a survivor
fails the run. Named so the QM mutation sweep (mutate-*.py) does not glob it.

  python3 -I tools/harness/fielderrors-mutants.py      # exit 0 only when caught == total
"""
import os, subprocess, sys, tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
SRC = os.path.join(HERE, "fielderrors.py")
base = open(SRC, encoding="utf-8").read()
MINE = 'mine = bool(frames) or blame == "Facteur"'
MUT = [
    ("frames no longer make an entry Facteur's", MINE, 'mine = blame == "Facteur"'),
    ("a message that blames Facteur no longer counts", MINE, "mine = bool(frames)"),
    ("a bare mention of Facteur in a message is charged to it", MINE, MINE + " or \"'Facteur'\" in msg"),
    ("FacteurFoo matches (path prefix too loose)", "Interface/AddOns/Facteur/([^\\]:>]+?)",
     "Interface/AddOns/Facteur\\w*/([^\\]:>]+?)"),
    ("exit code ignores unaccepted entries", "return 1 if bad else 0", "return 0"),
    ("a DB with no errors table is accepted",
     'if not isinstance(db, dict) or not isinstance(db.get("errors"), dict):', "if False:"),
    ("unparsable file is not exit 2",
     '        print("fielderrors: NOT RUN -- %s: %s" % (path, ex), file=out)\n        return 2',
     '        print("fielderrors: NOT RUN -- %s: %s" % (path, ex), file=out)\n        return 0'),
    ("accepted list ignored", 'bad = [c for c in mine if c["sig"] not in accepted]', "bad = [c for c in mine]"),
]

work = tempfile.mkdtemp(prefix="mut-fielderrors-", dir=os.environ.get("TMPDIR") or None)
env = dict(os.environ, TMPDIR=work)
caught = survived = invalid = 0
for i, (name, a, b) in enumerate(MUT):
    if base.count(a) != 1:
        print("INVALID  %s -- anchor found %d times" % (name, base.count(a)))
        invalid += 1
        continue
    p = os.path.join(work, "m%d.py" % i)
    with open(p, "w", encoding="utf-8") as f:
        f.write(base.replace(a, b, 1))
    r = subprocess.run([sys.executable, "-I", p, "--selftest"], capture_output=True, text=True,
                       encoding="utf-8", errors="replace", env=env)
    out = r.stdout + r.stderr
    if r.returncode != 0:
        caught += 1
        why = [l for l in out.splitlines() if l.startswith("FAIL")]
        print("CAUGHT   %s  -> %s" % (name, why[0][:80] if why else "crash: " + out.strip().splitlines()[-1][:70]))
    else:
        survived += 1
        print("SURVIVED %s" % name)
print("fielderrors mutants: caught=%d survived=%d invalid=%d of %d" % (caught, survived, invalid, len(MUT)))
sys.exit(0 if caught == len(MUT) else 1)
