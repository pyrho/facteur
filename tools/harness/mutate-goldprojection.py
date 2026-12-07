#!/usr/bin/env python3
"""mutate-goldprojection.py -- prove tools/harness/goldprojection.lua is not vacuous.

-- anchors: Logic/Gold.lua: Gold.Projection, Gold.PROJ_MIN_SAMPLES
-- anchors: UI/GoldGraph.lua: GoldGraph.ProjectionLine, ProjectionDomain, RowLayout

QM-063 (time to target) + QM-072 (the drawn line) + QM-089 (the widened axis) +
QM-099 (the crossing endpoint and the 7-day floor) + QM-111 (one ETA switch).
Twenty mutants, one broken tree each, one `goldprojection.lua` run. P1-P7 are
QM-063's fit/text mutants; P8-P13 are the six the QM-072 card names; P15-P21 are
the seven left of the QM-089 card's eight (P14 retired by QM-111); P22 is
QM-099's floor (its other two -- the endpoint and the carried bar -- are P18 and
P9, re-aimed).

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
  P8  a line for every state, ETA invented when there is none (QM-072 a)
        -> must FAIL: insufficient / flat / falling / reached all draw one.
  P9  the line starts from the newest bar, carried or not (QM-072 b)
        -> must FAIL: the carried fixture's x0 moves onto the inferred bar.
  P10 the x-axis is padded to fit the ETA (QM-072 c)
        -> must FAIL: the bars no longer sit where the same fixture puts them.
  P11 a texture created per dot per redraw (QM-072 d)
        -> must FAIL: the page's texture count grows on the second draw.
  P12 every step kept, 2px wide: a solid 2px line instead of the dash (QM-072 e)
        -> must FAIL: 51 dots where the pitch allows 10, and none of them 1px.
  P13 the sentence back at the meta 7 (QM-072 f)
        -> must FAIL: it no longer states 8 physical px at any uiScale.
  P14 RETIRED BY QM-111: "the ETA is added with the switch OFF" no longer exists
        -- the domain is only built while ETA is on (proven by mutate-qm108.py).
  P15 a refusal state still expands the axis (QM-089 b)
        -> must FAIL: insufficient / flat / falling / reached all resize the plot.
  P16 a hit frame for a future bucket (QM-089 c)
        -> must FAIL: bucket 50 exists and is shown, and its no-sample tick draws.
  P17 no "now" divider (QM-089 d)
        -> must FAIL: measured and predicted hours are one continuous field.
  P18 the segment still ends on the axis' end (QM-099)
        -> must FAIL: x1 = 485 / 509 instead of the 2-day crossing at 243.5.
  P19 the scale does not carry the target (QM-089 f)
        -> must FAIL: the ceiling stops at the data and the line ends on the top edge.
  P20 the cap is not applied (QM-089 g)
        -> must FAIL: a 400-day ETA asks for 9,649 buckets instead of 553.
  P21 the switch is not saved PER TOON (a plain account-wide boolean)
        -> must FAIL: the second character inherits the first one's choice.
  P22 the 7-day floor is dropped (QM-099)
        -> must FAIL: one future bar instead of 168, and [29]'s per-range answer.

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

# QM-072: the paths default to the repo, but every one can be pointed elsewhere
# (QM_SRC / QM_HARNESS / QM_MUT) so the sweep can run against a FROZEN copy of the
# tree -- a sibling worker writing src/ mid-sweep turns a real catch into noise.
REPO = os.environ.get("QM_REPO", "C:/Users/black/wow-addons/quartermaster")
HARNESS = os.environ.get("QM_HARNESS", REPO + "/tools/harness")
SRC = os.environ.get("QM_SRC", REPO + "/src/Facteur")
MUT = os.environ.get("QM_MUT", REPO + "/scratch/qm-mut")
NODE = os.environ.get("QM_NODE", "C:/Users/black/AppData/Local/hermes/tools/node-26.12.1-win32-x64/node.exe")
NODE_PATH = os.environ.get("QM_NODE_MODULES", "C:/Users/black/.local/facteur-tooling/node_modules")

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
        (U, "        text = GoldGraph.ProjectionText(model.projection, model.target,\n"
            "            line ~= nil and line.clipped or false,\n"
            "            (type(dom) == \"table\" and dom.capped and dom.capText) or nil)",
            "        S.projCache = S.projCache or GoldGraph.ProjectionText(model.projection, model.target,\n"
            "            line ~= nil and line.clipped or false,\n"
            "            (type(dom) == \"table\" and dom.capped and dom.capText) or nil)\n"
            "        text = S.projCache"),
    ]),
    ("P6-line-drawn-with-no-target", [
        (U, "    if not target or target <= 0 then return nil end          -- no target, no line",
            "    if not target then target = 0 end"),
    ]),
    # P7 (QM-063's "a second dashed line on the plot must be observable") is
    # RETIRED by QM-072, on purpose: the projection now DRAWS, so the A/B it
    # proved ("the texture count does not move when the line is switched off")
    # was replaced by the pool checks in blocks [4]/[12]/[16], and P8-P13 all
    # fail only if those marks are read from the page.
    # ---- QM-072: the DRAWN line. The card names six mutants; each is a source
    # edit that must produce a NAMED FAIL from tools/harness/goldprojection.lua.
    ("P8-line-drawn-for-a-refusal-state", [
        (U, "    if type(proj) ~= \"table\" or proj.state ~= \"ready\" then return nil end\n"
            "    local eta = tonumber(proj.etaSeconds)",
            "    if type(proj) ~= \"table\" then return nil end\n"
            "    local eta = tonumber(proj.etaSeconds) or 86400"),
    ]),
    ("P9-line-drawn-from-a-carried-bar", [
        (U, "    local index\n    for i = #bars, 1, -1 do\n"
            "        local bar = bars[i]\n"
            "        if type(bar) == \"table\" and not bar.carried and GoldGraph.HasSample(bar) then",
            "    local index\n    for i = #bars, 1, -1 do\n"
            "        local bar = bars[i]\n"
            "        if type(bar) == \"table\" and GoldGraph.HasSample(bar) then"),
    ]),
    ("P10-axis-rescaled-to-fit-the-eta", [
        # QM-084: re-anchored. QM-073 replaced the floored UI-unit slot formula
        # with GoldGraph.RowLayout (whole device pixels), so the old two-line
        # pattern was gone and this mutant had silently stopped applying. The rule
        # is unchanged -- a forecast must not reseat the x-axis -- so the layout is
        # now asked for a DIFFERENT bucket count whenever the model carries an eta.
        # QM-089: re-anchored again -- the row is laid out across the EXPANDED
        # domain now, so the pattern is the new call. The rule is unchanged: with
        # the switch OFF the ETA must not touch the layout.
        (U, "    local L = GoldGraph.RowLayout((model.domain and model.domain.buckets) or n, GoldGraph.UIScale())",
            "    local etaH = (model.projection and tonumber(model.projection.etaSeconds) or 0) / 3600\n"
            "    local L = GoldGraph.RowLayout(((model.domain and model.domain.buckets) or n)\n"
            "        + (etaH > 0 and 1 or 0), GoldGraph.UIScale())"),
    ]),
    ("P11-a-new-texture-per-redraw", [
        (U, "            local tex = dots[shown]\n"
            "            if not tex then break end   -- the pool covers the longest segment; never grow it",
            "            local tex = S.plot:CreateTexture(nil, \"ARTWORK\")\n"
            "            tex:SetTexture(WHITE8X8)"),
    ]),
    ("P12-solid-2px-instead-of-the-1px-dash", [
        (U, "        if (k % DASH_PITCH) < DASH_ON then", "        if true then"),
        (U, "            tex:SetPoint(\"BOTTOMLEFT\", S.plot, \"BOTTOMLEFT\", p.x, p.y)\n"
            "            tex:SetSize(1, 1)",
            "            tex:SetPoint(\"BOTTOMLEFT\", S.plot, \"BOTTOMLEFT\", p.x, p.y)\n"
            "            tex:SetSize(2, 1)"),
    ]),
    ("P13-sentence-back-to-meta-size", [
        # QM-084: re-anchored. QM-074/QM-076 moved the sentence's role inside
        # FootString (`FootString(f)`), so the old `FS(f, ..., "body")` line is
        # gone. The rule is unchanged -- the sentence states 8 physical px, not the
        # 7 px meta role -- so the mutant now pins 7 px on the projection string
        # AFTER it is built, which is what a wrong role would look like.
        (U, "    S.projFS = FootString(f)",
            "    S.projFS = FootString(f)\n"
            "    if type(ns.Skin) == \"table\" and type(ns.Skin.TextPx) == \"function\" then\n"
            "        ns.Skin.TextPx(S.projFS, 7)\n"
            "    end"),
    ]),
    # ---- QM-089/QM-099: the PROJ switch and the x-domain. Each edit must
    # produce a NAMED FAIL from goldprojection.lua.
    # (a) RETIRED BY QM-111: the old mutant proved "the ETA's room is added even
    #     with the switch OFF" by passing `showProj` (false) into ProjectionDomain.
    #     QM-111 merged the two switches: the domain is only BUILT while ETA is
    #     on, so there is no off-with-eta-room state left to break. The gate is
    #     proven by mutate-qm108.py (MA/MB) instead.
    # (b) a refusal state still expands the axis (the domain is built for any
    #     page with a target, ready or not). QM-111's gate is one `useEta`, so
    #     this mutant drops the ready guard only.
    ("P15-expansion-when-the-state-is-not-ready", [
        (U, "    if useEta then",
            "    if eta and target > 0 then"),
    ]),
    # (c) the bar loop runs to the DOMAIN, not to the measurements: a hit frame
    #     (and its no-sample tick) for a bucket that has not happened yet.
    ("P16-a-hit-frame-for-a-future-bucket", [
        (U, "    for i = 1, n do\n        local b = BarAt(i)",
            "    for i = 1, L.n do\n        local b = BarAt(i)"),
        (U, "    for i = n + 1, #S.bars do S.bars[i].hit:Hide() end",
            "    for i = #S.bars + 1, #S.bars do S.bars[i].hit:Hide() end"),
    ]),
    # (d) no divider between measured and predicted hours.
    ("P17-no-now-divider", [
        (U, "    if type(dom) == \"table\" and S.plot and type(L) == \"table\" then",
            "    if false then"),
    ]),
    # (e) the segment still stops on the axis' end instead of the crossing: the
    #     QM-089 branch, restored. [21] (507.5 vs 509), [12] (152.3 vs 485) and
    #     [28] (243.5 vs 485) all name it.
    ("P18-line-still-ends-on-the-axis-end", [
        (U, "    if edge < x0 then edge = x0 end\n    local clipped = false",
            "    if edge < x0 then edge = x0 end\n"
            "    if type(dom) == \"table\" then x1 = edge end\n"
            "    local clipped = false"),
    ]),
    # (f) the y-axis does not carry the target with ETA on, so the line has
    #     nowhere to end ([24] on: the ceiling stops at the data). QM-112: the
    #     carry is the ready fit's domain, not a saved switch.
    ("P19-scale-does-not-include-the-target", [
        (U, "    local carryTarget = (domain ~= nil)",
            "    local carryTarget = false"),
    ]),
    # (g) no cap: a 400-day ETA turns the 7d chart into a 9,649-bucket sliver.
    ("P20-cap-not-applied", [
        (U, "    local capped = want > capExtra",
            "    local capped = false"),
    ]),
    # (h) the switch is not saved PER TOON: a plain account-wide boolean, so the
    #     second character inherits the first one's choice.
    ("P21-switch-not-persisted", [
        (U, "    book[key] = on and true or false",
            "    cfg.eta = on and true or false"),
    ]),
    # ---- QM-099: the 7-day floor. One bar, whatever the range: every page with
    # a forecast shrinks back to the samples' window ([20], [28], [29] name it).
    ("P22-the-7-day-floor-is-dropped", [
        (U, "    local ahead = math.ceil(PROJ_MIN_AHEAD / perBar)",
            "    local ahead = 1"),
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
