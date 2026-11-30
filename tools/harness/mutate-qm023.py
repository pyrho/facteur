#!/usr/bin/env python3
# mutate-qm023.py -- QM-023: professions affinity off. Each mutant is ONE literal
# replacement in a copy of src/Quartermaster; the suite that owns the behaviour
# must print a real "FAIL <check name>" line. A copy that does not parse is
# BROKEN (not counted), a 0 PASS / 0 FAIL run is NOT-RUN.
#
#   python mutate-qm023.py [tag ...]
#
# Copies land in scratch/qm023/mut/<tag>.
import os, shutil, subprocess, sys

REPO = "C:/Users/black/wow-addons/quartermaster"
SRC = REPO + "/src/Quartermaster"
HARNESS = REPO + "/tools/harness"
SCR = "C:/Users/black/AppData/Local/hermes/profiles/mcnabb/cache/scratch"
OUT = SCR + "/qm023/mut"
NODE = "C:/Users/black/AppData/Local/hermes/tools/node-26.12.1-win32-x64/node.exe"
env = dict(os.environ, NODE_PATH=SCR + "/luacheck/node_modules")

J = "Logic/Judge.lua"
# (tag, what, file, old, new, [suites that must FAIL])
M = [
 ("A1", "the material -> profession route is back (step 3 mails a trade good)", J,
  "    local tradeGood = entry.classID == Professions.TRADE_GOODS\n",
  "    local tradeGood = entry.classID == Professions.TRADE_GOODS\n"
  "    do\n"
  "        local roleKey = Professions.SUBCLASS_TO_ROLE[entry.subclassID]\n"
  "        local toon = roleKey and ns.Alts:Toon(roleKey)\n"
  "        if toon and not IsMe(toon) then\n"
  "            return \"mail\", \"Material for your craft\", toon\n"
  "        end\n"
  "    end\n",
  ["harness", "ux1"]),

 ("A2", "a trade good is parked on the bank alt again (the step-5 catch-all)", J,
  "    if tradeGood then return \"look\", \"No AH price yet\", nil, hint end\n",
  "    if tradeGood then\n"
  "        local parked = ns.Alts:Bank()\n"
  "        if parked and not IsMe(parked) then return \"mail\", \"bank alt\", parked end\n"
  "        return \"look\", \"No AH price yet\", nil, hint\n"
  "    end\n",
  ["harness", "ux1"]),

 ("A3", "a DE number above the vendor/AH mails the item to the enchanter again", J,
  "        if disenchant and disenchant > math.max(vendor, ahNet or 0) then\n"
  "            hint = (\"DE ~%s\"):format(Money(disenchant))\n"
  "        end\n",
  "        if disenchant and disenchant > math.max(vendor, ahNet or 0) then\n"
  "            local enchanter = ns.Alts:Toon(\"enchanting\")\n"
  "            if enchanter and not IsMe(enchanter) then\n"
  "                return \"mail\", (\"DE ~%s\"):format(Money(disenchant)), enchanter\n"
  "            end\n"
  "            hint = (\"DE ~%s\"):format(Money(disenchant))\n"
  "        end\n",
  ["qm016"]),

 ("A4", "a bound item is kept for disenchanting when the enchanter is this toon", J,
  "            if vendor > 0 then\n"
  "                return \"vendor\", (\"Vendor %s\"):format(Money(vendor)), nil, hint\n"
  "            end\n",
  "            if disenchant and IsMe(ns.Alts:Toon(\"enchanting\")) then\n"
  "                return \"keep\", (\"DE ~%s\"):format(Money(disenchant))\n"
  "            end\n"
  "            if vendor > 0 then\n"
  "                return \"vendor\", (\"Vendor %s\"):format(Money(vendor)), nil, hint\n"
  "            end\n",
  ["qm016"]),
]


def run(srcdir, suite):
    r = subprocess.run([NODE, "run.js", srcdir, "harness.lua", suite + ".lua"], cwd=HARNESS,
                       env=env, capture_output=True, text=True)
    lines = (r.stdout + r.stderr).splitlines()
    p = sum(1 for l in lines if l.startswith("PASS"))
    f = [l for l in lines if l.startswith("FAIL")]
    if p == 0 and not f:
        return "NOT-RUN", p, len(f), [l for l in lines if "rror" in l][:2]
    return ("CAUGHT" if f else "SURVIVED"), p, len(f), f[:3]


def main():
    only = set(sys.argv[1:])
    bad = 0
    for tag, what, rel, old, new, suites in M:
        if only and tag not in only:
            continue
        d = f"{OUT}/{tag}"
        if os.path.exists(d):
            shutil.rmtree(d)
        shutil.copytree(SRC, d)
        p = f"{d}/{rel}"
        s = open(p, encoding="utf8", newline="").read()
        n = s.count(old)
        if n != 1:
            print(f"{tag} SKIPPED: pattern occurs {n}x in {rel}")
            bad += 1
            continue
        open(p, "w", encoding="utf8", newline="").write(s.replace(old, new, 1))
        chk = subprocess.run([NODE, "check.js", d], cwd=HARNESS, env=env, capture_output=True, text=True)
        if chk.returncode != 0:
            print(f"{tag} BROKEN: mutant does not parse -- not counted")
            bad += 1
            continue
        print(f"{tag}  {what}  [{rel}]")
        for suite in suites:
            st, pa, fa, why = run(d, suite)
            print(f"   {suite:8} {st:8} pass={pa} fail={fa}")
            for l in why:
                print("        " + l[:170])
            if st != "CAUGHT":
                bad += 1
    print("ALL CAUGHT" if bad == 0 else f"{bad} NOT CAUGHT")
    return 1 if bad else 0


sys.exit(main())
