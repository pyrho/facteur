#!/usr/bin/env python3

"""
-- anchors: UI/Orders.lua: UI.CopyOpen, UI.CopyClose, UI.BuildCopy, UI.AuctionatorClick, UI.AddOpen
-- anchors: Logic/Auctionator.lua: A.Export
"""
"""mutate-orderscopy.py -- prove the AUCTIONATOR copy-popup checks are not vacuous.

Field defect (BugGrabber, 2026-12-05): the AUCTIONATOR button called CopyToClipboard, which the real client
refuses for addons (ADDON_ACTION_FORBIDDEN), and the click still said "copied". The fix shows the list SELECTED
in a popup box for the player's Ctrl+C and never calls the clipboard. orders-auctionator.lua [6] owns the promises;
one mutant each:

  M1  the click calls CopyToClipboard again (UI)          -> "the restricted clipboard call is NEVER made"
  M2  A.Export calls CopyToClipboard (Logic)              -> "the restricted clipboard call is NEVER made"
  M3  the popup is shown but the text is not selected     -> "focused, with THAT text selected"
  M4  the popup is shown but not focused                  -> "focused, with THAT text selected"
  M5  the popup is shown with no text in it               -> "holding exactly the batch string"
  M6  the chat line claims it copied (the 0.29.1 lie)     -> "selected for Ctrl+C, not that it copied"
  M7  typing into the box no longer restores the list     -> "typing into it restores the list"
  M8  CLOSE does not hide the popup                       -> "CLOSE hides it"
  M9  opening + ORDER leaves the copy popup over it       -> "opening + ORDER closes it"
  M10 no open order: Export still answers true            -> "and it says so"

A mutant counts as CAUGHT only when a real FAIL line naming the expected check appears. ``0 PASS / 0 FAIL`` is
SUITE-DID-NOT-RUN, a pattern that no longer exists is INVALID, a suite that fails elsewhere is not "caught".

    python3 tools/harness/mutate-orderscopy.py
"""
import os
import shutil
import subprocess
import sys
import tempfile

REPO = "C:/Users/black/wow-addons/quartermaster"
SRC = os.environ.get("QM_SRC", REPO + "/src/Facteur")
HARNESS = os.environ.get("QM_HARNESS", REPO + "/tools/harness")
NODE = "C:/Users/black/AppData/Local/hermes/tools/node-26.12.1-win32-x64"
MODULES = os.environ.get("QM_NODE_MODULES", "C:/Users/black/.local/facteur-tooling/node_modules")


def native(p):
    # mutations.sh exports QM_* as MSYS paths (/c/Users/...); a native python would write to C:\c\Users\...
    if len(p) > 2 and p[0] == "/" and p[1].isalpha() and p[2] == "/":
        return p[1].upper() + ":" + p[2:]
    return p


SRC, HARNESS = native(SRC), native(HARNESS)
MUTROOT = native(os.environ.get("QM_MUT") or tempfile.mkdtemp(prefix="mut-orderscopy-"))

ORD = os.path.join("UI", "Orders.lua")
AUC = os.path.join("Logic", "Auctionator.lua")
CLIP = 'pcall(rawget(_G, "CopyToClipboard") or function() end, %s)'

MUTANTS = [
    ("M1 the click calls CopyToClipboard again", [
        (ORD, '    local ok = ran and got == true and type(payload) == "string" and UI.CopyOpen(payload)\n',
         "    " + (CLIP % "payload") + "\n"
         '    local ok = ran and got == true and type(payload) == "string" and UI.CopyOpen(payload)\n'),
    ], "the restricted clipboard call is NEVER made"),
    ("M2 A.Export calls CopyToClipboard", [
        (AUC, '    if text == "" then return false, "no open orders" end\n    return true, text\n',
         '    if text == "" then return false, "no open orders" end\n    ' + (CLIP % "text") + "\n    return true, text\n"),
    ], "the restricted clipboard call is NEVER made"),
    ("M3 shown but the text is not selected", [
        (ORD, "    pop.box:SetFocus()\n    pop.box:HighlightText()\n    return true\n",
         "    pop.box:SetFocus()\n    return true\n"),
    ], "focused, with THAT text selected"),
    ("M4 shown but not focused", [
        (ORD, "    pop.box:SetFocus()\n    pop.box:HighlightText()\n    return true\n",
         "    pop.box:HighlightText()\n    return true\n"),
    ], "focused, with THAT text selected"),
    ("M5 shown with no text in it", [
        (ORD, "    pop.box:SetText(text)\n    pop:Show()\n", "    pop:Show()\n"),
    ], "holding exactly the batch string"),
    ("M6 the chat line claims it copied", [
        (ORD, 'ns.Print("orders: the Auctionator list is selected - press Ctrl+C, then paste it into Auctionator")',
         'ns.Print("orders: copied the Auctionator list - press Ctrl+C")'),
    ], "selected for Ctrl+C, not that it copied"),
    ("M7 typing no longer restores the list", [
        (ORD, "        if userInput and S.copyText then\n            self:SetText(S.copyText)\n            self:HighlightText()\n        end\n",
         "        if false then end\n"),
    ], "typing into it restores the list"),
    ("M8 CLOSE does not hide the popup", [
        (ORD, "function UI.CopyClose()\n    if S.copy then S.copy:Hide() end\n", "function UI.CopyClose()\n"),
    ], "CLOSE hides it"),
    ("M9 + ORDER leaves the copy popup over it", [
        (ORD, "        if S.copy and S.copy:IsShown() then UI.CopyClose() end   -- both sit at the page's top right\n        pop:Show()\n",
         "        pop:Show()\n"),
    ], "opening + ORDER closes it"),
    ("M10 no open order: Export still answers true", [
        (AUC, '    if text == "" then return false, "no open orders" end\n    return true, text\n', "    return true, text\n"),
    ], "and it says so"),
]


def env():
    e = dict(os.environ)
    e["PATH"] = NODE + os.pathsep + e.get("PATH", "")
    e["NODE_PATH"] = MODULES
    return e


def run_suite(addon_src):
    r = subprocess.run(["node", "run.js", addon_src.replace("\\", "/"), "harness.lua", "orders-auctionator.lua"],
                       cwd=HARNESS, env=env(), capture_output=True, text=True, timeout=600,
                       encoding="utf-8", errors="replace")
    text = r.stdout + r.stderr
    lines = text.splitlines()
    return (sum(1 for l in lines if l.startswith("PASS")), sum(1 for l in lines if l.startswith("FAIL")), lines)


def main():
    bp, bf, bl = run_suite(SRC)
    print("baseline: %d PASS / %d FAIL" % (bp, bf))
    if bf or bp == 0:
        print("\n".join(bl[-12:]))
        print("BASELINE IS NOT GREEN -- refusing to score mutants")
        return 2
    caught = survived = invalid = 0
    for n, (name, edits, want) in enumerate(MUTANTS, 1):
        dest = os.path.join(MUTROOT, "oc-%d" % n)
        if os.path.isdir(dest):
            shutil.rmtree(dest)
        shutil.copytree(SRC, dest)
        bad = None
        for rel, old, new in edits:
            path = os.path.join(dest, rel)
            with open(path, encoding="utf-8", newline="") as fh:
                code = fh.read().replace("\r\n", "\n")
            if code.count(old) != 1:
                bad = "pattern not found exactly once in %s (%d)" % (rel, code.count(old))
                break
            with open(path, "w", encoding="utf-8", newline="") as fh:
                fh.write(code.replace(old, new))
        if bad:
            print("INVALID  %s -- %s" % (name, bad))
            invalid += 1
            continue
        p, f, lines = run_suite(dest)
        if any(l.startswith("FAIL") and want in l for l in lines):
            verdict = "CAUGHT"
            caught += 1
        elif p == 0 and f == 0:
            verdict = "SUITE-DID-NOT-RUN"
            invalid += 1
        else:
            verdict = "SURVIVED" if f == 0 else "SURVIVED (failed elsewhere)"
            survived += 1
        print("%s %s (%d PASS / %d FAIL) -- wants '%s'" % (verdict, name, p, f, want))
        if verdict != "CAUGHT":
            for l in lines:
                if l.startswith("FAIL") or "RUN error" in l:
                    print("    " + l[:200])
        shutil.rmtree(dest, ignore_errors=True)
    print("orderscopy: caught=%d survived=%d invalid=%d of %d" % (caught, survived, invalid, len(MUTANTS)))
    return 0 if caught == len(MUTANTS) else 1


if __name__ == "__main__":
    sys.exit(main())
