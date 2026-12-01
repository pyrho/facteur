#!/usr/bin/env python3
"""mutate-goldprojection.py -- prove tools/harness/goldprojection.lua is not vacuous.

QM-063 (time to target). Six mutants, one broken tree each, one
`goldprojection.lua` run. They are the six the card names:

  P1  the fit runs against the BUCKET INDEX (i = 1..n), not the sample times
        -> must FAIL: the irregular 0h / 1h / 25h fixture answers 10,000 a
           step instead of the hand-computed 814.54 copper an hour, and the
           24-hour hole stops being invisible.
  P2  no minimum-sample / minimum-span guard
        -> must FAIL: two samples and a three-hour span both answer "ready".
  P3  sign error, falling reported as rising (rate negated before the tests)
        -> must FAIL: a rising series classifies as falling and vice versa.
  P4  noise floor removed (threshold 0)
        -> must FAIL: a 2-copper drift over three days projects a number.
  P5  the ETA text CACHED on the page (computed once, reused)
        -> must FAIL: 7d -> all leaves the 7d line on screen.
  P6  the line drawn with NO target (the nil guard becomes a default of 0)
        -> must FAIL: a targetless page carries "to 0c: ..." in the footer.

Run:  python tools/harness/mutate-goldprojection.py
CAUGHT   = the run printed a real `FAIL  ` line.
SURVIVED = PASS lines and no FAIL.
INVALID  = the suite never ran (no PASS/FAIL), e.g. a load error -- not a catch,
           whatever the exit code says.
"""
import os
import shutil
import subprocess
import sys

REPO = "C:/Users/black/wow-addons/quartermaster"
HARNESS = REPO + "/tools/harness"
SRC = REPO + "/src/Facteur"
MUT = REPO + "/scratch/qm-mut"
NODE = "C:/Users/black/AppData/Local/hermes/tools/node-26.12.1-win32-x64/node.exe"
NODE_PATH = "C:/Users/black/AppData/Local/hermes/profiles/mcnabb/cache/scratch/luacheck/node_modules"

G = "Logic/Gold.lua"
U = "UI/GoldGraph.lua"

# tag, [(file, exact old text, new text)]
MUTANTS = [
    ("P1-fit-against-bucket-index", [
        (G, "        sx = sx + (tonumber(rows[i].t) - t0) / 3600",
            "        sx = sx + i"),
        (G, "        local dx = (tonumber(rows[i].t) - t0) / 3600 - mx",
            "        local dx = i - mx"),
    ]),
    ("P2-no-minimum-sample-or-span-guard", [
        (G, "    if not slope or n < Gold.PROJ_MIN_SAMPLES or span < Gold.PROJ_MIN_SPAN then",
            "    if not slope then"),
    ]),
    ("P3-sign-error-falling-read-as-rising", [
        (G, "    local rate, noise = out.ratePerDay, Gold.PROJ_NOISE * chars",
            "    local rate, noise = -out.ratePerDay, Gold.PROJ_NOISE * chars"),
    ]),
    ("P4-noise-floor-removed", [
        (G, "    local rate, noise = out.ratePerDay, Gold.PROJ_NOISE * chars",
            "    local rate, noise = out.ratePerDay, 0"),
    ]),
    ("P5-eta-text-cached-on-the-page", [
        (U, "        text = GoldGraph.ProjectionText(model.projection, model.target)",
            "        S.projCache = S.projCache or GoldGraph.ProjectionText(model.projection, model.target)\n"
            "        text = S.projCache"),
    ]),
    ("P6-line-drawn-with-no-target", [
        (U, "    if not target or target <= 0 then return nil end          -- no target, no line",
            "    if not target then target = 0 end"),
    ]),
    # the card's requirement 3 in its positive form: a projection line ON the plot.
    # It must fail the "same texture count with and without the line" check, i.e.
    # the suite CAN see a plot mark appearing.
    ("P7-a-second-dashed-line-on-the-plot", [
        (U, "        fs:SetText(text)\n        fs:Show()",
            "        fs:SetText(text)\n        fs:Show()\n"
            "        local mt = S.plot:CreateTexture(nil, \"ARTWORK\", nil, 0)\n"
            "        mt:SetTexture(\"Interface\\\\Buttons\\\\WHITE8X8\")\n"
            "        mt:SetSize(2, 1)\n"
            "        mt:Show()"),
    ]),
]


def run_node(addon_dir):
    env = dict(os.environ)
    env["NODE_PATH"] = NODE_PATH
    proc = subprocess.run(
        [NODE, HARNESS + "/run.js", addon_dir, HARNESS + "/harness.lua", HARNESS + "/goldprojection.lua"],
        cwd=HARNESS, env=env, capture_output=True, text=True, encoding="utf-8",
        errors="replace",
    )
    return proc.stdout + proc.stderr


def fresh_copy(tag):
    dst = MUT + "/qm063proj-" + tag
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


def main():
    if not os.path.isdir(MUT):
        os.makedirs(MUT)
    caught = survived = invalid = 0
    for tag, edits in MUTANTS:
        root = fresh_copy(tag)
        ok = True
        for rel, old, new in edits:
            if not apply(root, rel, old, new):
                print("APPLY FAILED %-42s (pattern gone from %s)" % (tag, rel))
                ok = False
                break
        if not ok:
            invalid += 1
            continue
        out = run_node(root)
        lines = out.splitlines()
        passes = [l for l in lines if l.startswith("PASS")]
        fails = [l for l in lines if l.startswith("FAIL")]
        run_error = [l for l in lines if l.startswith("RUN error") or "LOAD FAILED" in l
                     or l.startswith("SYNTAX") or "load error" in l]
        if not passes and not fails:
            print("INVALID  %-42s suite did not run (%d output lines)" % (tag, len(lines)))
            if run_error:
                print("         " + run_error[0][:170])
            invalid += 1
            continue
        if fails:
            caught += 1
            print("CAUGHT   %-42s %d PASS / %d FAIL" % (tag, len(passes), len(fails)))
            for l in fails[:4]:
                print("         " + l[:170])
        else:
            survived += 1
            print("SURVIVED %-42s %d PASS / 0 FAIL" % (tag, len(passes)))
    print("\ncaught=%d survived=%d invalid=%d of %d"
          % (caught, survived, invalid, len(MUTANTS)))
    return 0 if (survived == 0 and invalid == 0) else 1


if __name__ == "__main__":
    sys.exit(main())
