#!/usr/bin/env python3
"""fielderrors.py -- read the errors the REAL client captured, and say which ones are Facteur's.

The gate (stub suites + emulated client) cannot see what only the live game does: another addon's
taint, a protected call the client refuses without a Lua error, a real server event. BugGrabber
records all of that in its SavedVariables; this reads it. Read-only: it never writes the file.

  python3 -I tools/harness/fielderrors.py [BugGrabber.lua] [--since-session N] [--all] [--src DIR]
  python3 -I tools/harness/fielderrors.py --selftest

A Facteur error is an entry whose STACK holds a `Interface/AddOns/Facteur/` frame, or whose message
names 'Facteur' (ADDON_ACTION_FORBIDDEN / BLOCKED, `tainted by 'Facteur'`). Everything else is
OTHER, grouped by the addon the entry blames, so "OpenMap taints the objective tracker" is visible
but is not charged to Facteur.

Exit: 0 no un-accepted Facteur entry | 1 at least one | 2 NOT RUN (file missing / not a
BugGrabber DB). An empty-but-valid DB is 0 with `entries=0`; an unreadable one is 2, never green.
Accepted entries live in tools/harness/fielderrors.accepted (one signature per line, `--sig`).
"""
import os, re, sys, time, tempfile, subprocess

DEFAULT_SV = ("C:/Program Files (x86)/Battle.net/World of Warcraft/_forever_/WTF/Account/"
              "112735769#1/SavedVariables/!BugGrabber.lua")
HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.dirname(os.path.dirname(HERE))
ACCEPTED = os.path.join(HERE, "fielderrors.accepted")


# ----------------------------------------------------------------------------- Lua SV parser
class LuaErr(Exception):
    pass


_ESC = {"n": "\n", "r": "\r", "t": "\t", "\\": "\\", '"': '"', "'": "'", "a": "\a", "b": "\b",
        "f": "\f", "v": "\v", "\n": "\n"}


class P:
    def __init__(self, s):
        self.s, self.i = s, 0

    def ws(self):
        s = self.s
        while self.i < len(s):
            c = s[self.i]
            if c in " \t\r\n":
                self.i += 1
            elif s.startswith("--", self.i):
                if s.startswith("--[[", self.i):
                    j = s.find("]]", self.i)
                    self.i = len(s) if j < 0 else j + 2
                else:
                    j = s.find("\n", self.i)
                    self.i = len(s) if j < 0 else j + 1
            else:
                break

    def string(self):
        q = self.s[self.i]
        self.i += 1
        out = []
        s = self.s
        while self.i < len(s):
            c = s[self.i]
            if c == q:
                self.i += 1
                return "".join(out)
            if c == "\\":
                self.i += 1
                e = s[self.i]
                if e.isdigit():
                    j = self.i
                    while j < len(s) and j < self.i + 3 and s[j].isdigit():
                        j += 1
                    out.append(chr(int(s[self.i:j])))
                    self.i = j
                    continue
                out.append(_ESC.get(e, e))
                self.i += 1
            else:
                out.append(c)
                self.i += 1
        raise LuaErr("unterminated string")

    def value(self):
        self.ws()
        if self.i >= len(self.s):
            raise LuaErr("unexpected end")
        c = self.s[self.i]
        if c == "{":
            return self.table()
        if c in "\"'":
            return self.string()
        m = re.compile(r"-?\d+(\.\d+)?([eE][-+]?\d+)?|0[xX][0-9a-fA-F]+").match(self.s, self.i)
        if m:
            self.i = m.end()
            t = m.group(0)
            return int(t, 16) if t[:2].lower() == "0x" else (float(t) if re.search(r"[.eE]", t) else int(t))
        for kw, v in (("true", True), ("false", False), ("nil", None)):
            if self.s.startswith(kw, self.i):
                self.i += len(kw)
                return v
        raise LuaErr("bad value at %d: %r" % (self.i, self.s[self.i:self.i + 20]))

    def table(self):
        self.i += 1
        d, arr = {}, 0
        while True:
            self.ws()
            if self.i >= len(self.s):
                raise LuaErr("unterminated table")
            c = self.s[self.i]
            if c == "}":
                self.i += 1
                return d
            if c in ",;":
                self.i += 1
                continue
            if c == "[":
                self.i += 1
                k = self.value()
                self.ws()
                if self.s[self.i] != "]":
                    raise LuaErr("expected ]")
                self.i += 1
                self.ws()
                if self.s[self.i] != "=":
                    raise LuaErr("expected =")
                self.i += 1
                d[k] = self.value()
                continue
            m = re.compile(r"([A-Za-z_]\w*)\s*=(?!=)").match(self.s, self.i)
            if m:
                self.i = m.end()
                d[m.group(1)] = self.value()
                continue
            arr += 1
            d[arr] = self.value()

    def top(self):
        out = {}
        while True:
            self.ws()
            if self.i >= len(self.s):
                return out
            m = re.compile(r"([A-Za-z_]\w*)\s*=").match(self.s, self.i)
            if not m:
                raise LuaErr("expected a global assignment at %d" % self.i)
            self.i = m.end()
            out[m.group(1)] = self.value()


def load_db(path):
    with open(path, encoding="utf-8", errors="replace") as f:
        t = P(f.read()).top()
    db = t.get("BugGrabberDB")
    if not isinstance(db, dict) or not isinstance(db.get("errors"), dict):
        raise LuaErr("no BugGrabberDB.errors table")
    return db


# ----------------------------------------------------------------------------- classification
FRAME_FAC = re.compile(r"Interface/AddOns/Facteur/([^\]:>]+?)\]?:(\d+)")
ADDON_IN_PATH = re.compile(r"Interface/AddOns/([^/\]:>]+)/")
BLAME = [re.compile(r"AddOn '([^']+)' tried"), re.compile(r"tainted by '([^']+)'"),
         re.compile(r"Lua Taint: ([^\s\\]+)")]


def classify(e):
    msg = str(e.get("message", ""))
    stack = str(e.get("stack", ""))
    first = msg.split("\n")[0]
    frames = list(dict.fromkeys(FRAME_FAC.findall(stack)))  # `[f]:678` and `<f:678>` are one frame
    blame = None
    for rx in BLAME:
        m = rx.search(msg)
        if m:
            blame = m.group(1)
            break
    if blame is None:
        for m in ADDON_IN_PATH.finditer(stack):
            a = m.group(1)
            if not a.startswith("Blizzard_") and a not in ("!BugGrabber", "BugSack"):
                blame = a
                break
    # Facteur code ON the stack is Facteur's to look at even when another addon's taint is blamed;
    # a bare mention of the name in a message is not (`AddOn 'OpenMap' tried ... on frame 'Facteur'`).
    mine = bool(frames) or blame == "Facteur"
    top = frames[0][0] if frames else ""
    return {"first": first, "frames": frames, "blame": blame or "Blizzard/unknown", "mine": mine,
            "sig": "%s @ %s" % (first[:100], top or "-")}


def src_line(srcdir, rel, n):
    p = os.path.join(srcdir, rel.replace("/", os.sep))
    try:
        with open(p, encoding="utf-8", errors="replace") as f:
            for i, ln in enumerate(f, 1):
                if i == n:
                    return ln.strip()[:90]
    except OSError:
        return "(file not in tree)"
    return "(line past end)"


def run(path, since_session=None, show_all=False, srcdir=None, out=sys.stdout, accepted_path=ACCEPTED):
    srcdir = srcdir or os.path.join(REPO, "src", "Facteur")
    try:
        db = load_db(path)
    except (OSError, LuaErr) as ex:
        print("fielderrors: NOT RUN -- %s: %s" % (path, ex), file=out)
        return 2
    accepted = set()
    if os.path.isfile(accepted_path):
        accepted = {ln.strip() for ln in open(accepted_path, encoding="utf-8") if ln.strip() and not ln.startswith("#")}
    entries = [db["errors"][k] for k in sorted(db["errors"]) if isinstance(db["errors"][k], dict)]
    if since_session is not None:
        entries = [e for e in entries if isinstance(e.get("session"), (int, float)) and e["session"] >= since_session]
    mine, other = [], {}
    for e in entries:
        c = classify(e)
        c["e"] = e
        if c["mine"]:
            mine.append(c)
        else:
            other.setdefault(c["blame"], []).append(c)
    bad = [c for c in mine if c["sig"] not in accepted]
    for c in mine:
        e = c["e"]
        when = time.strftime("%Y-%m-%d %H:%M", time.localtime(e["time"])) if isinstance(e.get("time"), (int, float)) else "?"
        tag = "ACCEPTED" if c["sig"] in accepted else "FACTEUR"
        print("%s  session %s  x%s  %s" % (tag, e.get("session", "?"), e.get("counter", "?"), when), file=out)
        print("    %s" % c["first"][:200], file=out)
        for rel, n in c["frames"]:
            print("    at %s:%s    %s" % (rel, n, src_line(srcdir, rel, int(n))), file=out)
        print("    sig: %s" % c["sig"], file=out)
    if other:
        print("OTHER (not Facteur's), by the addon the entry blames:", file=out)
        for a in sorted(other, key=lambda k: -len(other[k])):
            ex = other[a][0]["first"][:110]
            print("    %3d  %-22s e.g. %s" % (len(other[a]), a, ex), file=out)
            if show_all:
                for c in other[a]:
                    print("           - %s" % c["first"][:150], file=out)
    sess = "" if since_session is None else " since-session=%s" % since_session
    print("fielderrors: entries=%d facteur=%d unaccepted=%d other=%d%s" %
          (len(entries), len(mine), len(bad), sum(len(v) for v in other.values()), sess), file=out)
    return 1 if bad else 0


# ----------------------------------------------------------------------------- self test
def _sv(entries):
    def esc(s):
        return s.replace("\\", "\\\\").replace('"', '\\"').replace("\n", "\\n")
    rows = []
    for e in entries:
        rows.append("\t\t{\n" + "".join('\t\t\t["%s"] = %s,\n' % (k, ('"%s"' % esc(v)) if isinstance(v, str) else v)
                                      for k, v in e.items()) + "\t\t},")
    return 'BugGrabberDB = {\n\t["session"] = 9,\n\t["errors"] = {\n' + "\n".join(rows) + "\n\t},\n}\n"


def selftest():
    forbidden = {  # shaped like the real 2026-12-05 entry
        "message": "[ADDON_ACTION_FORBIDDEN] AddOn 'Facteur' tried to call the protected function 'UNKNOWN()'.",
        "stack": "[C]: ?\n[C]: in function 'pcall'\n[Interface/AddOns/Facteur/Logic/Auctionator.lua]:207: in function <Interface/AddOns/Facteur/Logic/Auctionator.lua:202>\n",
        "session": 8, "counter": 2, "time": 1796430547}
    taint = {  # shaped like the real OpenMap-taints-Blizzard entry: NO Facteur frame
        "message": "GetAuraDataByIndex(): Auras cannot be accessed when secret while tainted by 'OpenMap'\nLua Taint: OpenMap",
        "stack": "[C]: in function 'GetAuraDataByIndex'\n[Interface/AddOns/Blizzard_MawBuffs/Blizzard_MawBuffs.lua]:4: in function 'ShouldShowMawBuffs'\n",
        "session": 9, "counter": 2, "time": 1796434151}
    lookalike = {"message": "boom", "stack": "[Interface/AddOns/FacteurFoo/x.lua]:1: in function 'y'\n", "session": 9, "counter": 1, "time": 1}
    tricky = {"message": 'quote " and back\\slash and\nnewline', "stack": "[Interface/AddOns/Facteur/UI/Main.lua]:12: in function 'Build'\n", "session": 9, "counter": 1, "time": 1}
    msgonly = {"message": "[ADDON_ACTION_BLOCKED] AddOn 'Facteur' tried to call the protected function 'Frame:Show()'.",
               "stack": "[Interface/AddOns/Blizzard_SharedXML/Foo.lua]:3: in function 'Bar'\n", "session": 9, "counter": 1, "time": 1}
    fac_under_taint = {"message": "attempt to compare a secret number value (execution tainted by 'OpenMap')\nLua Taint: OpenMap",
                       "stack": "[Interface/AddOns/Facteur/UI/Main.lua]:2200: in function 'Paint'\n", "session": 9, "counter": 1, "time": 1}
    name_only = {"message": "[ADDON_ACTION_BLOCKED] AddOn 'OpenMap' tried to call the protected function 'Frame:Show()' on 'Facteur'.",
                 "stack": "[Interface/AddOns/Blizzard_SharedXML/Foo.lua]:3: in function 'Bar'\n", "session": 9, "counter": 1, "time": 1}
    tmp = tempfile.mkdtemp(prefix="fielderrors-selftest-", dir=os.environ.get("TMPDIR") or None)
    cases = [
        ("clean DB (no entries) is 0, not 'not run'", _sv([]), 0, "entries=0"),
        ("only another addon's taint is 0 and shows as OTHER", _sv([taint]), 0, "OpenMap"),
        ("FacteurFoo is NOT Facteur", _sv([lookalike]), 0, "facteur=0"),
        ("a Facteur frame is exit 1", _sv([forbidden]), 1, "unaccepted=1"),
        ("both: still 1, taint stays OTHER", _sv([forbidden, taint]), 1, "other=1"),
        ("a message that blames Facteur counts even with a Blizzard-only stack", _sv([msgonly]), 1, "unaccepted=1"),
        ("Facteur on the stack of an OpenMap-tainted error is still flagged", _sv([fac_under_taint]), 1, "unaccepted=1"),
        ("another addon's error that merely mentions 'Facteur' is NOT flagged", _sv([name_only]), 0, "facteur=0"),
        ("escaped quotes/newlines parse, entry is Facteur's", _sv([tricky]), 1, "unaccepted=1"),
        ("garbage file is 2 (NOT RUN)", "this is not a saved variables file {{{", 2, "NOT RUN"),
        ("a Lua file with no BugGrabberDB is 2", 'Other = { ["errors"] = {} }\n', 2, "NOT RUN"),
        ("a missing file is 2", None, 2, "NOT RUN"),
    ]
    fails = 0
    import io
    for i, (name, text, want_rc, want_txt) in enumerate(cases):
        p = os.path.join(tmp, "case%d.lua" % i)
        if text is not None:
            with open(p, "w", encoding="utf-8") as f:
                f.write(text)
        buf = io.StringIO()
        rc = run(p, out=buf, accepted_path=os.path.join(tmp, "none.accepted"))
        ok = rc == want_rc and want_txt in buf.getvalue()
        fails += 0 if ok else 1
        print("%s  %s  (rc=%s want=%s)" % ("ok  " if ok else "FAIL", name, rc, want_rc))
    # an accepted signature turns exit 1 into 0 -- and the signature comes from the tool itself
    p = os.path.join(tmp, "acc.lua")
    with open(p, "w", encoding="utf-8") as f:
        f.write(_sv([forbidden]))
    acc = os.path.join(tmp, "acc.accepted")
    with open(acc, "w", encoding="utf-8") as f:
        f.write("# test\n" + classify(forbidden)["sig"] + "\n")
    buf = io.StringIO()
    rc = run(p, out=buf, accepted_path=acc)
    ok = rc == 0 and "ACCEPTED" in buf.getvalue()
    fails += 0 if ok else 1
    print("%s  an accepted signature downgrades 1 -> 0 and prints ACCEPTED  (rc=%s)" % ("ok  " if ok else "FAIL", rc))
    print("fielderrors selftest: %d cases, %d failed" % (len(cases) + 1, fails))
    return 1 if fails else 0


def main(argv):
    if "--selftest" in argv:
        return selftest()
    if "--sig" in argv:
        return 0
    since, show_all, path, src = None, False, None, None
    it = iter(argv)
    for a in it:
        if a == "--since-session":
            since = int(next(it))
        elif a == "--all":
            show_all = True
        elif a == "--src":
            src = next(it)
        elif not a.startswith("--"):
            path = a
    return run(path or DEFAULT_SV, since, show_all, src)


if __name__ == "__main__":
    getattr(sys.stdout, "reconfigure", lambda **k: None)(encoding="utf-8", errors="replace")
    sys.exit(main(sys.argv[1:]))
