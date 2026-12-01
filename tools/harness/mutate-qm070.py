#!/usr/bin/env python3
"""mutate-qm070.py -- prove the QM-070 band-parity suite is not vacuous.

QM-070 (the CTA "looks bigger" because it is OUTLINED and its neighbour is not).
Five mutants, the ones the card names. One broken tree each, one suite run --
`ctafit`, the suite that owns the window's footer.

  A  the shipped bug back: Skin.ActionFont forces Skin.FontFlags() (EUI's
     OUTLINE) onto the CTA string while the ghost stays plain
        -> must FAIL: [band *] ...the SAME flags (the outline belongs to the
           string, not to the CTA). It is also the case [band *] "the theme's
           flag reaches NEITHER footer label" exists for.
  B  the CTA given a step-larger size (Skin.PX.header, 9 physical px)
        -> must FAIL: [band *] ...and the SAME stated physical size (__qmPx).
  C  the CTA with an even SetSpacing (2 px) while the ghost has none AND a
     different size -- the permitted difference (letterspacing) riding along
     with the forbidden one (size)
        -> must FAIL: [band *] ...and the SAME stated physical size (__qmPx).
     C is why the parity test is not "compare what changed": a difference the
     rule ALLOWS must not mask the one it forbids.
  D  a per-button outline reserved in the CTA's box only (the QM-042/061 shape
     of the bug: pay the outlined string two extra pixels of box)
        -> must FAIL: [band *] the CTA's label box fits its button.
  E  two different separator constants: the footer draws a bullet (U+2022) while
     the summary keeps the middot
        -> must FAIL: [dot] the CTA's drawn string is built from Main.DOT (and
           [dot] no second separator glyph exists in src/).

Run:  python tools/harness/mutate-qm070.py
CAUGHT   = the run printed the ASSERTION the mutant was aimed at (`FAIL  ` ...).
CAUGHT?  = it printed some other FAIL -- a broken tree, not proof of this rule.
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

K = "UI/Skin.lua"
M = "UI/Main.lua"

SUITE = "ctafit"

# tag, [(file, exact old text, new text)], the FAIL fragment it must print
MUTANTS = [
    ("A-actionfont-forces-the-theme-flag", [
        # The SHIPPED path, end to end: the CTA built by ActionFont (which forces
        # the theme flag) instead of the band's shared helper, so the footer
        # itself wears the mismatch again -- a mutant that only broke the helper
        # would leave the footer plain and prove nothing about the band.
        (M, "        Main.FooterLabel(b, width - 14, ctaPx)",
            "        b.label = ns.FontString(b, nil, \"OVERLAY\", \"GameFontNormalSmall\")\n"
            "        b.label:SetPoint(\"CENTER\", b, \"CENTER\", 0, 0)\n"
            "        b.label:SetWidth(width - 14)\n"
            "        b.label:SetJustifyH(\"CENTER\")\n"
            "        b.label:SetJustifyV(\"MIDDLE\")\n"
            "        b.label:SetWordWrap(false)\n"
            "        ns.Skin.ActionFont(b.label, ctaSize)\n"
            "        ns.Skin.TextPx(b.label, ctaPx)\n"
            "        Shadow(b.label)"),
        (K, '    flags = type(flags) == "string" and flags or ""\n    if not Skin.FontPath() then',
            '    flags = Skin.FontFlags() or (type(flags) == "string" and flags or "")\n    if not Skin.FontPath() then'),
    ], "...the SAME flags (the outline belongs to the string, not to the CTA)"),
    ("B-cta-a-step-larger-than-its-neighbour", [
        (M, "        Main.FooterLabel(b, width - 14, ctaPx)",
            "        Main.FooterLabel(b, width - 14, 9)"),
    ], "...and the SAME stated physical size (__qmPx)"),
    ("C-even-spacing-plus-a-different-size", [
        (M, "        Main.FooterLabel(b, width - 14, ctaPx)",
            "        Main.FooterLabel(b, width - 14, 9)"),
        (M, "            b.label:SetSpacing(ctaSize * (tonumber(ACT.em) or 0.06))",
            "            b.label:SetSpacing(2)"),
    ], "...and the SAME stated physical size (__qmPx)"),
    ("D-outline-reserved-in-the-cta-box-only", [
        (M, "        b.label:SetHeight(box)",
            "        box = box + Main.PhysPx(2)\n        b.label:SetHeight(box)"),
    ], "the CTA's label box fits its button"),
    ("E-a-second-separator-glyph-in-the-footer", [
        (M, '    mailButton.label:SetText(live and (("FILL %s %d"):format(DOT, count)) or "FILL MAIL")',
            '    mailButton.label:SetText(live and (("FILL \\226\\128\\162 %d"):format(count)) or "FILL MAIL")'),
    ], "the CTA's drawn string is built from Main.DOT"),
]


def run_node(addon_dir, suite):
    env = dict(os.environ)
    env["NODE_PATH"] = NODE_PATH
    proc = subprocess.run(
        [NODE, HARNESS + "/run.js", addon_dir, HARNESS + "/harness.lua", HARNESS + "/" + suite + ".lua"],
        cwd=HARNESS, env=env, capture_output=True, text=True, encoding="utf-8",
        errors="replace",
    )
    return proc.stdout + proc.stderr


def fresh_copy(tag):
    dst = MUT + "/qm070-" + tag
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
    for tag, edits, must in MUTANTS:
        root = fresh_copy(tag)
        ok = True
        for rel, old, new in edits:
            if not apply(root, rel, old, new):
                print("APPLY FAILED %-44s (pattern gone from %s)" % (tag, rel))
                ok = False
                break
        if not ok:
            invalid += 1
            continue
        out = run_node(root, SUITE)
        lines = out.splitlines()
        passes = [l for l in lines if l.startswith("PASS")]
        fails = [l for l in lines if l.startswith("FAIL")]
        run_error = [l for l in lines if l.startswith("RUN error") or "LOAD FAILED" in l
                     or l.startswith("SYNTAX") or "load error" in l]
        if not passes and not fails:
            print("INVALID  %-44s suite did not run (%d output lines)" % (tag, len(lines)))
            if run_error:
                print("         " + run_error[0][:170])
            invalid += 1
            continue
        named = [l for l in fails if must in l]
        if fails:
            caught += 1
            # a catch is only the ASSERTION we aimed at: a FAIL from an unrelated
            # block would mean the mutant broke something else and the suite's
            # coverage claim for this rule is unproven.
            state = "CAUGHT  " if named else "CAUGHT? "
            print("%s %-44s %d PASS / %d FAIL  (%s)"
                  % (state, tag, len(passes), len(fails),
                     "named assertion" if named else "NOT the named assertion: " + must))
            for l in (named or fails)[:3]:
                print("         " + l[:170])
        else:
            survived += 1
            print("SURVIVED %-44s %d PASS / 0 FAIL" % (tag, len(passes)))
    print("\ncaught=%d survived=%d invalid=%d of %d"
          % (caught, survived, invalid, len(MUTANTS)))
    return 0 if (survived == 0 and invalid == 0 and caught == len(MUTANTS)) else 1


if __name__ == "__main__":
    sys.exit(main())
