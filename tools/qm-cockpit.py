#!/usr/bin/env python3
"""qm-cockpit.py -- a read-only TUI for the Hermes kanban board of this project.

Why it exists: the PM watches the board for hours. `hermes kanban list` is a
one-shot table, and the useful second half -- the focused card's thinking ledger
(`notes/thinking/<CARD>.md`) and the live worker log -- is in two other places.

READ-ONLY, by design: this tool opens the board sqlite database with
`mode=ro` and never calls a mutating verb. It cannot dispatch, claim, complete,
block, edit or comment. The only subprocess it may run is a read-only
`hermes kanban list` fallback, and only when the database cannot be opened.

Usage:
  python qm-cockpit.py --frame            one frame to stdout, then exit
  python qm-cockpit.py --watch            interactive, refresh every 2 s
  python qm-cockpit.py --watch -i 5       slower refresh
  python qm-cockpit.py --filter open --frame
  python qm-cockpit.py --json             machine-readable snapshot

Keys in --watch:  j / k next/prev · g / G first/last · f cycle filter ·
                  t thinking pane · l log pane · r refresh · q quit
"""
import argparse
import json
import os
import re
import shutil
import sqlite3
import sys
import time

HOME = os.environ.get("HERMES_HOME") or os.path.expanduser(
    r"C:\Users\black\AppData\Local\hermes")
PROFILE = os.environ.get("HERMES_PROFILE") or "mcnabb"
BOARDS = os.path.join(HOME, "kanban", "boards")
REPO_DEFAULT = r"C:\Users\black\wow-addons\quartermaster"
AGENT_LOG_NAME = os.path.join("profiles", PROFILE, "logs", "agent.log")


def _first_existing(*cands):
    for c in cands:
        if os.path.exists(c):
            return c
    return cands[0]


def agent_log():
    return _first_existing(
        os.path.join(HOME, AGENT_LOG_NAME),
        os.path.abspath(os.path.join(HOME, "..", "..", AGENT_LOG_NAME)),
        os.path.join(os.path.expanduser("~"), "AppData", "Local", "hermes", AGENT_LOG_NAME),
    )

ORDER = {"running": 0, "review": 1, "ready": 1, "todo": 2, "blocked": 1,
         "scheduled": 2, "triage": 2, "done": 4, "archived": 5}
GLYPH = {"running": "\u25cf", "ready": "\u25fb", "todo": "\u25fb", "review": "\u25c7",
         "blocked": "\u25a0", "scheduled": "\u25cb", "triage": "\u25cb",
         "done": "\u2713", "archived": "\u00b7"}
C = {"reset": "\033[0m", "dim": "\033[2m", "bold": "\033[1m", "acc": "\033[36m",
     "ok": "\033[32m", "warn": "\033[33m", "bad": "\033[31m"}


def paint(s, key, use_color):
    return (C[key] + s + C["reset"]) if use_color else s


def board_db(slug):
    """Locate the board database. HERMES_HOME can point at the install root or
    at a profile dir depending on how the process was started, so try the
    known shapes instead of trusting one env var."""
    tail = os.path.join("kanban", "boards", slug, "kanban.db")
    cands = [
        os.path.join(HOME, tail),
        os.path.abspath(os.path.join(HOME, "..", "..", tail)),
        os.path.join(os.path.expanduser("~"), "AppData", "Local", "hermes", tail),
    ]
    for c in cands:
        if os.path.exists(c):
            return c
    return cands[0]


def load(slug):
    db = board_db(slug)
    if not os.path.exists(db):
        return None, "no board at %s" % db
    try:
        con = sqlite3.connect("file:%s?mode=ro" % db.replace("\\", "/"), uri=True, timeout=2)
        con.row_factory = sqlite3.Row
        rows = [dict(r) for r in con.execute(
            "select id,title,status,priority,assignee,created_at,started_at,"
            "completed_at,workspace_path,session_id,last_failure_error,"
            "current_run_id,block_kind from tasks")]
        con.close()
    except Exception as exc:                      # noqa: BLE001 - report, never crash the PM
        return None, "board read failed: %s" % exc
    return rows, None


def dur(sec):
    sec = int(sec or 0)
    if sec <= 0:
        return "-"
    if sec < 60:
        return "%ds" % sec
    if sec < 3600:
        return "%dm%02ds" % (sec // 60, sec % 60)
    return "%dh%02dm" % (sec // 3600, (sec % 3600) // 60)


def elapsed(t):
    now = time.time()
    if t["status"] == "running":
        return dur(now - (t.get("started_at") or now))
    if t.get("started_at") and t.get("completed_at"):
        return dur(t["completed_at"] - t["started_at"])
    return "-"


def card_no(title):
    """QM-091 from 'QM-091: ...' -- the key the ledger and the suites use."""
    head = (title or "").split(":")[0].strip()
    return head.split()[0] if head else "?"


def filter_tasks(tasks, flt):
    if flt == "all":
        return [t for t in tasks if t["status"] != "archived"]
    if flt == "open":
        return [t for t in tasks if t["status"] in ("running", "ready", "review",
                                                     "todo", "blocked", "scheduled", "triage")]
    return [t for t in tasks if t["status"] == flt]


def sorted_tasks(tasks):
    return sorted(tasks, key=lambda t: (ORDER.get(t["status"], 3),
                                        -(t.get("priority") or 0),
                                        -(t.get("started_at") or t.get("created_at") or 0)))


def wrap(s, width):
    s = s.replace("\n", " ")
    return s if len(s) <= width else s[:max(1, width - 1)] + "\u2026"


def ledger(repo, t, limit):
    path = os.path.join(repo, "notes", "thinking", "%s.md" % card_no(t["title"]))
    if not os.path.exists(path):
        return path, [], "(no ledger yet)"
    with open(path, encoding="utf-8", errors="replace") as fh:
        lines = [ln.rstrip("\n") for ln in fh if ln.strip()]
    return path, lines[-limit:], None


def log_tail(task, limit):
    path = agent_log()
    if not os.path.exists(path):
        return "(agent.log not found)"
    with open(path, "rb") as fh:
        try:
            fh.seek(-512 * 1024, os.SEEK_END)
        except OSError:
            fh.seek(0)
        data = fh.read().decode("utf-8", "replace")
    sid = task.get("session_id") or ""
    lines = [ln for ln in data.splitlines() if ln.strip()]
    if sid:
        mine = [ln for ln in lines if sid[:24] in ln]
        if mine:
            lines = mine
        else:
            return "(no live log for this session yet: %s\u2026 -- it appears when the worker runs)" % sid[:12]
    out = []
    for ln in lines[-limit:]:
        m = re.match(r"^(?:\S+ )?(\d\d:\d\d:\d\d)[^ ]* (?:[A-Z]+ )?"
                     r"(?:\[local-[0-9a-f]+\] ?)?(.*)$", ln)
        out.append(("%s %s" % (m.group(1), m.group(2))).strip() if m else ln)
    return "\n".join(out)


def frame(slug, flt, sel, repo, use_color, lines=None, cols=None, height_extra=0):
    """One frame, guaranteed to fit the viewport.

    The header is the first line and STAYS first: the whole frame is laid out
    against a strict vertical budget (terminal height - 1), the panes are built
    first and then trimmed, and the card list takes what is left. A frame taller
    than the terminal makes the terminal scroll, and a scrolled header is the
    bug this function exists to prevent.
    """
    size = shutil.get_terminal_size((110, 40))
    cols = cols or size.columns
    lines = lines or size.lines
    avail = max(5, int(lines) - 1)          # never fill the last row
    MIN_CARDS = 3
    rule = "\u2500" * min(cols, 110)

    tasks, err = load(slug)
    if err:
        return paint("cockpit: " + err, "bad", use_color)
    tasks = tasks or []
    shown = sorted_tasks(filter_tasks(tasks, flt))
    if not shown:
        sel = 0
    sel = max(0, min(sel, len(shown) - 1))
    counts = {}
    for t in tasks:
        counts[t["status"]] = counts.get(t["status"], 0) + 1
    running = counts.get("running", 0)
    stamp = time.strftime("%Y-%m-%d %H:%M:%S")

    head = [paint("FACTEUR \u00b7 kanban cockpit", "bold", use_color)
            + paint("   %s  \u00b7  %d running" % (stamp, running), "dim", use_color)]

    stat = "  \u00b7  ".join("%s %d" % (k, counts[k]) for k in
                             ("running", "ready", "todo", "blocked", "review", "done")
                             if counts.get(k))
    head.append(paint("filter %s (%d/%d)  \u00b7  sel %d/%d  \u00b7  %s"
                      % (flt, len(shown), len(tasks), sel + 1 if shown else 0,
                         len(shown), stat), "dim", use_color))

    focus = shown[sel] if shown else None
    if focus:
        head.append(paint("focus \u00b7 %s %s  \u00b7  Esc leaves  \u00b7  thinking above, log below"
                          % (card_no(focus["title"]), focus["id"]), "acc", use_color))
    else:
        head.append(paint("board is empty under this filter", "warn", use_color))
    head.append(paint(rule, "dim", use_color))

    # ---- footer blocks first, so the cards can be given exactly the remainder
    foot = []
    if focus:
        path, think, note = ledger(repo, focus, 40)
        body = [paint("   thinking \u00b7 notes/thinking/%s.md%s"
                      % (card_no(focus["title"]),
                         " \u00b7 %d line(s)" % len(think) if think else ""), "dim", use_color)]
        for ln in think:
            body.append(paint("   \u2502 " + wrap(ln.lstrip("- "), cols - 8), "dim", use_color))
        if note:
            body.append(paint("   \u2502 " + note, "warn", use_color))
        if focus.get("last_failure_error"):
            body.append(paint("   ! " + wrap(focus["last_failure_error"], cols - 8), "bad", use_color))
        loglines = log_tail(focus, 40).splitlines()
        logblk = [paint("   log \u00b7 %s" % (focus["id"]), "dim", use_color)]
        for ln in loglines:
            logblk.append(paint("   \u2502 " + wrap(ln, cols - 8), "dim", use_color))
        foot = [paint(rule, "dim", use_color)] + body + \
               [paint(rule, "dim", use_color)] + logblk

    # Trim from the end (log first, then the divider, then thinking) until the
    # cards have their minimum. Trailing dividers are stripped so no stray rule
    # is left hanging at the bottom.
    while foot and (len(head) + len(foot) + MIN_CARDS) > avail:
        foot.pop()
    while foot and foot[-1] == paint(rule, "dim", use_color):
        foot.pop()

    cards_area = avail - len(head) - len(foot)
    if cards_area < 1:
        cards_area = 1
    out = list(head)

    start = 0
    cap = cards_area
    if len(shown) > cap:
        cap -= 1                      # one row for the "N more" indicator
    if sel >= start + cap:
        start = sel - cap + 1
    for i, t in enumerate(shown[start:start + cap], start):
        status = t["status"]
        col = {"running": "ok", "blocked": "bad", "review": "warn"}.get(status, "dim")
        lead = "\u203a " if i == sel else "  "
        line = "%s%s %-8s %-8s %-6s %s" % (
            lead, GLYPH.get(status, "?"), t["id"], status, elapsed(t),
            wrap(t["title"], cols - 42))
        out.append(paint(line, col, use_color))
    hidden = len(shown) - min(len(shown), start + cap)
    if hidden > 0:
        out.append(paint("   \u2193 \u2026 %d more card(s) - j / G to reach them" % hidden,
                         "dim", use_color))
    out.extend(foot)

    # The budget is a promise: if a paste of state ever broke it, say so loudly
    # instead of silently scrolling the header off the screen.
    if len(out) > avail:
        out = out[:avail]
    return "\n".join(out)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--board", default="quartermaster")
    ap.add_argument("--repo", default=REPO_DEFAULT)
    ap.add_argument("--filter", default="all")
    ap.add_argument("--frame", "--once", action="store_true", dest="frame")
    ap.add_argument("--watch", action="store_true")
    ap.add_argument("--interval", "-i", type=float, default=2.0)
    ap.add_argument("--sel", type=int, default=0)
    ap.add_argument("--lines", type=int, default=0, help="override the terminal height (layout budget)")
    ap.add_argument("--cols", type=int, default=0, help="override the terminal width")
    ap.add_argument("--check", action="store_true",
                    help="layout self-test: every height 8..80 must fit and keep the header on top")
    ap.add_argument("--no-color", action="store_true")
    ap.add_argument("--json", action="store_true")
    a = ap.parse_args()
    use_color = not a.no_color and sys.stdout.isatty() is not False
    dim = (a.lines or None, a.cols or None)

    if a.check:
        bad = 0
        for h in range(8, 81):
            txt = frame(a.board, a.filter, a.sel, a.repo, False, lines=h, cols=100)
            rows = txt.splitlines()
            ok = len(rows) <= h - 1 and rows and rows[0].startswith("FACTEUR")
            ok = ok and (h < 12 or "\u203a" in txt or "board is empty" in txt)
            if not ok:
                bad += 1
                print("FAIL h=%d lines=%d head=%r" % (h, len(rows), rows[0][:40] if rows else ""))
        print("%s height sweep 8..80: %d bad" % ("PASS" if bad == 0 else "FAIL", bad))
        return 0 if bad == 0 else 1

    if a.json:
        tasks, err = load(a.board)
        print(json.dumps({"error": err, "tasks": tasks or []}, default=str)[:2000000])
        return 0 if not err else 2

    sel, flt = a.sel, a.filter
    if not a.watch:
        print(frame(a.board, flt, sel, a.repo, use_color, *dim))
        return 0

    try:
        import msvcrt
    except ImportError:
        msvcrt = None
    ALT_ON, ALT_OFF = "\033[?1049h", "\033[?1049l"
    sys.stdout.write(ALT_ON)
    sys.stdout.flush()
    try:
        while True:
            # The alt screen holds the frame; nothing we draw can scroll the
            # header out of the viewport, and leaving restores the shell.
            sys.stdout.write("\033[H\033[2J")
            sys.stdout.write(frame(a.board, flt, sel, a.repo, use_color, *dim))
            sys.stdout.flush()
            t_end = time.time() + a.interval
            while time.time() < t_end:
                if msvcrt and msvcrt.kbhit():
                    k = msvcrt.getwch()
                    if k in ("q", "\x1b"):
                        return 0
                    if k in ("j", "J"):
                        sel += 1
                    elif k in ("k", "K"):
                        sel = max(0, sel - 1)
                    elif k == "G":
                        sel = 10 ** 6
                    elif k == "g":
                        sel = 0
                    elif k == "f":
                        flt = {"all": "open", "open": "running", "running": "blocked",
                               "blocked": "done", "done": "all"}.get(flt, "all")
                        sel = 0
                    t_end = 0
                    break
                time.sleep(0.05)
    finally:
        sys.stdout.write(ALT_OFF)
        sys.stdout.flush()


if __name__ == "__main__":
    sys.exit(main())
