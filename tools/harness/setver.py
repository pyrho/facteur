"""Set the addon version in both places at once (toc + Core).

Usage: python3 setver.py <addon dir> <version>
Refuses to move backwards: a sibling card may already have bumped the ladder,
and silently demoting it would ship the wrong number.
"""
import re
import sys

root, version = sys.argv[1], sys.argv[2]
toc = root + "/Quartermaster.toc"
core = root + "/Core/Core.lua"

toc_text = open(toc, encoding="utf-8").read()
core_text = open(core, encoding="utf-8").read()

m = re.search(r"## Version: (\S+)", toc_text)
if not m:
    sys.exit("no ## Version line in " + toc)
current = m.group(1)


def key(v):
    return tuple(int(p) for p in v.split("."))


if key(version) < key(current):
    sys.exit("refusing to demote %s -> %s" % (current, version))

toc_text = toc_text.replace("## Version: " + current, "## Version: " + version, 1)
core_text, n = re.subn(r'ns\.version = "[^"]*"', 'ns.version = "%s"' % version, core_text,
                       count=1)
if n != 1:
    sys.exit("could not set ns.version in Core.lua")

open(toc, "w", encoding="utf-8", newline="").write(toc_text)
open(core, "w", encoding="utf-8", newline="").write(core_text)
print("version %s -> %s" % (current, version))
