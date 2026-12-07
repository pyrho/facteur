#!/usr/bin/env python3
"""QM-063 mutation sweep: the GOLD page's physical-pixel text.

-- anchors: UI/GoldGraph.lua: skin.TextBox, FS
-- anchors: UI/Skin.lua: Skin.TextBox

NUMBERING COLLISION -- this file belongs to card t_6ef1d326 (the GOLD page's physical-pixel text,
shipped in 0.26.6), NOT to the later card that re-used the QM-063 label (time-to-target projection,
t_2993e6a8). The projection's sweep is `tools/harness/mutate-goldprojection.py`; its note is
`notes/thinking/QM-063-projection.md`. Do not "fix" this file to mutate Gold.Projection.

Three mutants, each one broken tree and one `ctafit.lua` run. They answer the
card's two requirements (a site reverted, the helper made a no-op) plus the box
rule this card had to add so a converted chip label could pass the audit's
outline headroom:

  G1  one GoldGraph site back on the bare template size
        (chip.label = ns.FontString(..., "GameFontNormalSmall"), size = nil)
        -> must FAIL `[audit *]` at ALL FIVE scales, and the page-wide
           `[gold *]` block with it: the string states no `__qmPx`.
  G2  the file's own FS() helper made a no-op (`if false and ...`)
        -> must FAIL: 41 of 41 strings lose their stated size, so
           `converted == seen` and `stated == total` both go red.
  G3  the Box() helper frozen at the 12 UI units the page used to hardcode
        (the `math.max(need, Skin.TextBox(...))` floor removed and replaced by
        12 -- freezing only the `line + ...` term is EQUIVALENT: TextBox
        re-applies the floor, which is why this mutant aims at the floor)
        -> must FAIL where 12 units is less than the line box a body string
           needs: 0.5 (16 units) and 0.64 (13) today, and pass at 0.75 / 1.0 /
           1.25 -- the QM-042 clip pattern the card is about, inverted, and the
           scales that catch it are printed rather than assumed.

Run:  python tools/harness/mutate-qm063.py
CAUGHT  = the run printed a real `FAIL  ` line.
SURVIVED= the run printed PASS lines and no FAIL.
INVALID = the suite never ran (no PASS/FAIL), e.g. a load error -- that is not a
          catch, whatever the exit code says.
"""
import os
import shutil
import subprocess
import sys

REPO = "C:/Users/black/wow-addons/quartermaster"
HARNESS = REPO + "/tools/harness"
SRC = REPO + "/src/Facteur"
MUT = os.environ.get("QM_MUT", REPO + "/scratch/qm-mut")
NODE = os.environ.get("QM_NODE", "C:/Users/black/AppData/Local/hermes/tools/node-26.12.1-win32-x64/node.exe")
NODE_PATH = os.environ.get("QM_NODE_MODULES", "C:/Users/black/.local/facteur-tooling/node_modules")

SCALES = ("0.5", "0.64", "0.75", "1.0", "1.25")

# tag, [(file, exact old text, new text)], suite, expected ("red" | "green")
# QM-105: mutations.sh runs this sweep against a FROZEN export of the tree
# and hands the tree over in QM_SRC / QM_HARNESS. A hardcoded repo would
# read the LIVE tree instead, so a green mutant could prove bytes nobody ships.
SRC = os.environ.get("QM_SRC", SRC)
HARNESS = os.environ.get("QM_HARNESS", HARNESS)
MUTANTS = [
    ("G1-site-back-on-the-template", [
        ("UI/GoldGraph.lua",
         '    chip.label = FS(chip, "GameFontNormalSmall", "body")',
         '    chip.label = ns.FontString(chip, nil, "OVERLAY", "GameFontNormalSmall")'),
    ], "ctafit.lua", "red"),
    ("G2-FS-helper-is-a-no-op", [
        ("UI/GoldGraph.lua",
         '    if fs and type(skin) == "table" and type(skin.TextPx) == "function" then',
         '    if false and fs and type(skin) == "table" and type(skin.TextPx) == "function" then'),
    ], "ctafit.lua", "red"),
    ("G3-box-frozen-at-12-units", [
        ("UI/GoldGraph.lua",
         "            need = math.max(need, skin.TextBox(fs, PxFor(role)))",
         "            need = 12"),
    ], "ctafit.lua", "red"),
]


def run_node(addon_dir, harness_lua, suite_lua):
    env = dict(os.environ)
    env["NODE_PATH"] = NODE_PATH
    proc = subprocess.run(
        [NODE, HARNESS + "/run.js", addon_dir, harness_lua, suite_lua],
        cwd=HARNESS, env=env, capture_output=True, text=True, encoding="utf-8",
        errors="replace",
    )
    return proc.stdout + proc.stderr


def fresh_copy(tag):
    dst = MUT + "/qm063-" + tag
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


def scales_in(fails):
    hit = []
    for line in fails:
        for s in SCALES:
            for block in ("[audit %s]", "[gold %s]", "[headroom %s]"):
                if (block % s) in line and s not in hit:
                    hit.append(s)
    return hit


def main():
    if not os.path.isdir(MUT):
        os.makedirs(MUT)
    caught = survived = invalid = 0
    for tag, edits, suite, expect in MUTANTS:
        root = fresh_copy(tag)
        ok = True
        for rel, old, new in edits:
            if not apply(root, rel, old, new):
                print("APPLY FAILED %-34s (pattern gone from %s)" % (tag, rel))
                ok = False
                break
        if not ok:
            invalid += 1
            continue
        out = run_node(root, HARNESS + "/harness.lua", HARNESS + "/" + suite)
        lines = out.splitlines()
        passes = [l for l in lines if l.startswith("PASS")]
        fails = [l for l in lines if l.startswith("FAIL")]
        run_error = [l for l in lines if l.startswith("RUN error") or "LOAD FAILED" in l
                     or l.startswith("SYNTAX")]
        if not passes and not fails:
            print("INVALID  %-34s suite did not run (%d output lines)" % (tag, len(lines)))
            if run_error:
                print("         " + run_error[0][:170])
            invalid += 1
            continue
        if expect == "green":
            if fails:
                survived += 1
                print("CAUGHT   %-34s expected GREEN, got %d PASS / %d FAIL"
                      % (tag, len(passes), len(fails)))
            else:
                print("OK-GREEN %-34s %d PASS / 0 FAIL" % (tag, len(passes)))
            continue
        if fails:
            caught += 1
            print("CAUGHT   %-34s %d PASS / %d FAIL" % (tag, len(passes), len(fails)))
            for l in fails[:5]:
                print("         " + l[:170])
            tags = scales_in(fails)
            if tags:
                print("         scales that caught it: " + " / ".join(tags))
        else:
            survived += 1
            print("SURVIVED %-34s %d PASS / 0 FAIL" % (tag, len(passes)))
    print("\ncaught=%d survived=%d invalid=%d of %d"
          % (caught, survived, invalid, len(MUTANTS)))
    return 0 if (survived == 0 and invalid == 0) else 1


if __name__ == "__main__":
    sys.exit(main())
