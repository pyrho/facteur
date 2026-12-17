#!/usr/bin/env python3

"""
-- anchors: UI/Skin.lua: Skin
-- anchors: UI/Main.lua: Main
-- anchors: UI/Tabs.lua: Tabs
-- anchors: UI/Settings.lua: Settings

QM-253: a mutant run counts only when its SUITE reached its own end line. A run
that printed PASS lines and then died -- a Lua error inside a check, a V8
out-of-memory, a reclaimed job -- never printed the suite's summary, so nothing
it printed is scoreable: it is INVALID, never SURVIVED and never CAUGHT.
This runner enforces the rule itself: the QM-252 `END` regex below refuses a
truncated run. It imports no mutguard; tools/harness/test-mutguard.py still
drives this file's real code and proves the behaviour.
"""
"""QM-061 mutation sweep: every mutant below must turn ctafit.lua red.

Each run copies the working tree's src/ into scratch/qm-mut/qm061-<tag>, applies
ONE anchored replacement, and runs `node run.js <copy> harness.lua ctafit.lua`.
CAUGHT = the output holds a real `FAIL  ` line (a RUN error alone is INVALID --
it means the mutant broke the load instead of the rule).
"""
import os, re, shutil, subprocess, sys

REPO = "C:/Users/black/wow-addons/quartermaster"
HARNESS = REPO + "/tools/harness"
MUT = os.environ.get("QM_MUT", REPO + "/scratch/qm-mut")
NODE = os.environ.get("QM_NODE", "C:/Users/black/AppData/Local/hermes/tools/node-26.12.1-win32-x64/node.exe")
NODE_PATH = os.environ.get("QM_NODE_MODULES", "C:/Users/black/.local/facteur-tooling/node_modules")

# RETIRED BY QM-086 -- dead mutants found by the triage of the pre-QM-062
# generation. Each line names the card that replaced the code the pattern
# patched (or the release commit when the change landed without its own card).
# The list is the record; nothing leaves without a reason.
#
#   M7  spacing-literal -- the 0.63 letterspacing literal became a Skin token in 0.26.4
#       (7c7da54) and QM-072 moved the CTA's text into FooterLabel.
#
#   M12 cta-box-line-only -- QM-070 removed the CTA box/line clamp the mutant reverted
#       (notes/thinking/QM-070.md); mutate-qm070.py owns the CTA height.
# RETIRED BY QM-086 -- dead mutants found by the triage of the pre-QM-062
# generation. Each line names the card that replaced the code the pattern
# patched (or the release commit when the change landed without its own card).
# The list is the record; nothing leaves without a reason.
#
#   M6 event-unwired -- the suite checks 'UI_SCALE_CHANGED reached a frame that
#       listens' (ctafit [scale]) and goldfoot's page watch registers the SAME event,
#       so commenting out Skin's own RegisterEvent leaves another listener and the
#       count still passes. The event cannot be attributed to the skin's watch from
#       outside; the size rule it exists for is pinned by M2-scale-read-once and by
#       the 'CTA label is re-sized for the new scale' assertions.
# QM-105: mutations.sh runs this sweep against a FROZEN export of the tree
# and hands the tree over in QM_SRC / QM_HARNESS. A hardcoded repo would
# read the LIVE tree instead, so a green mutant could prove bytes nobody ships.
SRC = os.environ.get("QM_SRC", REPO + "/src/Facteur")
HARNESS = os.environ.get("QM_HARNESS", HARNESS)
MUTANTS = [
    ("M1-physpx-no-division", "UI/Skin.lua",
     "    return (tonumber(n) or 0) / Skin.Scale()",
     "    return (tonumber(n) or 0)",
     "PhysPx returns its argument (no division)"),
    ("M2-scale-read-once", "UI/Skin.lua",
     "    if refresh or not uiScale then",
     "    if not uiScale then",
     "the scale is read once at load and never on a scale change"),
    ("M3-sizes-back-to-10.5", "UI/Skin.lua",
     "    local size = Skin.PhysPx(px)",
     "    local size = 10.5",
     "every physical size re-pinned to the old 10.5"),
    ("M4-fit-pre-conversion", "UI/Main.lua",
     "        local size = k * step",
     "        local size = k",
     "the height fit uses the pre-conversion number as the font size"),
    ("M5-fullpx-noop", "UI/Main.lua",
     "    return skin.TextPx(fs, px or 8)",
     "    return fs",
     "the role helper never applies its size"),
    ("M8-site-reverted", "UI/Main.lua",
     '        row.label = Main.Px(ns.FontString(row, nil, "OVERLAY", "GameFontNormalSmall"), "body")\n'
     '        row.label:SetPoint("LEFT", 6, 0)\n'
     '        row.label:SetWidth(190)',
     '        row.label = ns.FontString(row, nil, "OVERLAY", "GameFontNormalSmall")\n'
     '        row.label:SetPoint("LEFT", 6, 0)\n'
     '        row.label:SetWidth(190)',
     "one call site goes back to the bare template size"),
    ("M9-tab-label-reverted", "UI/Tabs.lua",
     '    if ns.Main and type(ns.Main.Px) == "function" then ns.Main.Px(b.label, "body") end',
     '    -- mutant: the tab label keeps its template size',
     "the tab labels keep the template size"),
    # ---------------------------------------------------------------- round 2
    ("M10-textpx-raw-setfont", "UI/Skin.lua",
     "    if Skin.FontPath() then\n"
     "        Skin.Font(fs, size, flags)\n"
     "    else\n"
     "        pcall(fs.SetFont, fs, face, size, flags)\n"
     "    end",
     "    pcall(fs.SetFont, fs, face, size, flags)",
     "the re-size bypasses Skin.Font and drops the shadow restore"),
    ("M11-textbox-drops-outline", "UI/Skin.lua",
     "    return line + (Skin.Outlined(fs) and Skin.PhysPx(2) or 0)",
     "    return line",
     "the box rule loses the outline pixels (the +2)"),
    ("M13-settings-template-size", "UI/Settings.lua",
     '        ns.Skin.TextPx(fs, PX[role or "body"] or 8)',
     "        -- mutant: the page keeps its template size",
     "the SETTINGS page hands template sizes to SetFont again"),
    ("M14-half-pixel-size", "UI/Skin.lua",
     '    fs:SetFont(path, tonumber(sz) or 12, fl or "")',
     '    fs:SetFont(path, tonumber(sz) or 12.5, fl or "")',
     "a size literal ends in .5 (Polestar's nearest-half-pixel bug)"),
    ("M15-outlined-always-false", "UI/Skin.lua",
     '            return flags:find("OUTLINE", 1, true) ~= nil',
     "            return false",
     "Skin.Outlined never reports the outline flag"),
    ("M16-round-to-nearest-half", "UI/Skin.lua",
     "    return (tonumber(n) or 0) / Skin.Scale()",
     "    return math.floor((tonumber(n) or 0) / Skin.Scale() * 2 + 0.5) / 2",
     "the converted size is rounded to the nearest half pixel"),
]


# QM-252: a run is evidence only when the SUITE reached its own end line.
# ctafit's last act is `N passed, M failure(s)` (ctafit.lua). A run killed
# mid-file -- a Lua error, a V8 out-of-memory -- leaves PASS lines, no FAIL and
# NO end line, and used to score SURVIVED: that is how 16 mutants read as
# survivors while the same bytes caught every one of them from a complete run.
END = re.compile(r"^\d+ passed, \d+ failure\(s\)$", re.M)


def copy_tree(tag):
    dst = os.path.join(MUT, "qm061-" + tag)
    if os.path.exists(dst):
        shutil.rmtree(dst)
    shutil.copytree(SRC, dst)
    return dst


def run_suite(dst):
    env = dict(os.environ)
    env["NODE_PATH"] = NODE_PATH
    win_dst = (dst if os.name == "posix" else dst.replace("/", "\\"))
    p = subprocess.run([NODE, "run.js", win_dst, "harness.lua", "ctafit.lua"],
                       cwd=HARNESS, env=env, capture_output=True, text=True)
    return (p.stdout or "") + (p.stderr or "")


def run(tag, relpath, old, new, why):
    dst = copy_tree(tag)
    target = os.path.join(dst, relpath.replace("/", os.sep))
    with open(target, "r", encoding="utf-8", newline="") as f:
        text = f.read()
    if text.count(old) != 1:
        print("APPLY FAILED  %-24s (%d matches)  :: %s" % (tag, text.count(old), why))
        return "INVALID"
    with open(target, "w", encoding="utf-8", newline="") as f:
        f.write(text.replace(old, new, 1))
    out = run_suite(dst)
    fails = [ln for ln in out.splitlines() if ln.startswith("FAIL")]
    passes = len([ln for ln in out.splitlines() if ln.startswith("PASS")])
    # QM-252: order matters. A truncated run has PASS lines and no FAIL, so it
    # used to fall through to SURVIVED; it must be INVALID (nothing proven).
    if not END.search(out):
        verdict = "INVALID (stopped before the suite's end line)"
    elif fails:
        verdict = "CAUGHT"
    elif passes == 0:
        verdict = "INVALID (no PASS line)"
    else:
        verdict = "SURVIVED"
    print("%-14s %-24s PASS=%d FAIL=%d  :: %s" % (verdict, tag, passes, len(fails), why))
    if fails:
        print("               first kill: " + fails[0][:150])
    return verdict


def main():
    os.makedirs(MUT, exist_ok=True)
    # QM-252: the UNMUTATED suite first. A suite that cannot finish green proves
    # nothing about a mutant, and mutations.sh reports a refusal by that name
    # (`BASELINE IS NOT GREEN`) instead of reading it as a survivor.
    bout = run_suite(copy_tree("__baseline__"))
    bpass = len([ln for ln in bout.splitlines() if ln.startswith("PASS")])
    bfails = [ln for ln in bout.splitlines() if ln.startswith("FAIL")]
    bend = END.search(bout)
    if not bend or bfails or bpass == 0:
        print("BASELINE IS NOT GREEN  the unmutated ctafit run is not a complete, green run")
        print("baseline: %d PASS / %d FAIL (end line %s)"
              % (bpass, len(bfails), "present" if bend else "MISSING"))
        print("\ncaught=0 survived=0 invalid=%d of %d" % (len(MUTANTS), len(MUTANTS)))
        sys.exit(1)
    print("baseline: %d PASS / 0 FAIL (the suite reached its end line)" % bpass)
    results = {}
    for tag, relpath, old, new, why in MUTANTS:
        results[tag] = run(tag, relpath, old, new, why)
    caught = len([v for v in results.values() if v == "CAUGHT"])
    invalid = len([v for v in results.values() if v.startswith("INVALID")])
    survived = len(results) - caught - invalid
    print("\ncaught=%d survived=%d invalid=%d of %d"
          % (caught, survived, invalid, len(MUTANTS)))
    sys.exit(0 if (survived == 0 and invalid == 0) else 1)


main()
