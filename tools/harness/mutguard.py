#!/usr/bin/env python3
"""mutguard.py -- QM-253: a mutant run is evidence only when its SUITE reached
its own end line.

The hole this closes (QM-252 named it, found it in seven runners, and the PM's
review found it in the other 122): every suite ends by printing a summary line --
`1197 passed, 0 failure(s)`, `orders: 527 passed, 0 failed`, `qm102: 51 PASS,
0 FAIL` -- and every mutant runner scores its mutant from the run's stdout
PASS/FAIL lines WITHOUT reading that summary. A suite killed mid-file (a Lua
error inside a check, a V8 out-of-memory, a reclaimed job) therefore leaves
PASS lines and no FAIL, and the runner calls that SURVIVED. It was never a
survivor: it was a run that stopped before the end of the suite.

The guard is deliberately ONE function, used by every registered runner:

    out = mutguard.guard(out, SUITE)

* complete output (the suite printed its summary) -> `out` returned UNCHANGED,
  byte for byte: no existing verdict, threshold or needle moves because of this
  module;
* truncated output -> a single `RUN error: ...` line naming the suite, how many
  PASS lines were thrown away and the error run.js printed. The runner's own
  classifier already treats "no PASS and no FAIL" (or an `errors` line) as
  INVALID / SUITE-DID-NOT-RUN / BASELINE IS NOT GREEN, so a truncated run can
  never score SURVIVED, and -- because the PASS/FAIL evidence is dropped before
  the needle test -- a crash that printed a few FAILs first can never score
  CAUGHT either.

A runner that runs SEVERAL suites per mutant must ask `mutguard.is_complete(out)`
rather than trusting "no PASS at all": the healthy suite's PASS lines survive and
mask the dead one, so only an explicit read of the truncated suite reads INVALID.
`is_complete()` is the boolean half of `complete()` and the ONLY reader of the
tuple a runner should call -- `if not mutguard.complete(text):` is dead code,
because `(False, why)` is still a truthy tuple (QM-253 review round 1).

Why the summary is the right signal and not `run.js`'s exit code: run.js exits
non-zero for a truncated run, but it ALSO exits non-zero for a suite that
finished and then `error()`ed on its own failures -- the runners correctly count
those FAILs. Only the suite's own end line separates "it finished" from "it
stopped". The table below is every summary format the harness ships; self_check()
walks the suites on disk and refuses an unlisted one, so a new suite cannot
reintroduce the hole by inventing a format nobody taught the guard.
"""
import re

# ---------------------------------------------------------------- end markers
# One anchored pattern per summary format shipped by tools/harness/*.lua.
# `self_check()` proves this list covers every suite that prints a summary.
END_PATTERNS = (
    re.compile(r"^\d+ passed, \d+ failure\(s\)$"),        # ctafit, ahpanel, ux1..ux4, qm2xx
    re.compile(r"^\d+ passed, \d+ failed$"),              # qm016, syndicator
    re.compile(r"^[a-z][\w-]*: \d+ passed, \d+ failed$"),  # orders, orders-recipe, orders-auctionator
    re.compile(r"^[a-z][\w-]*: \d+ PASS, \d+ FAIL$"),      # qm102, qm183
    re.compile(r"^== \S+ :: \d+ PASS / \d+ FAIL ==$"),     # upgrade, upgrade_pawn
    re.compile(r"^[a-z][\w-]*: \d+ checks, \d+ failed$"),  # disenchant
    re.compile(r"^[a-z][\w-]*: \d+ FAIL$"),                # qm014
    re.compile(r"^checks_ok=\d+ fail=\d+$"),               # itemindex
    re.compile(r"^rules-diff: \d+ passed, \d+ failed \(\d+ checks\)$"),
    re.compile(r"^\d+ failure\(s\)$"),                     # harness.lua / autocomplete legacy
)

# A suite whose summary is built by CONCATENATION (no format string to read), so
# self_check() cannot derive its sample from the source: the literal it prints is
# pinned here and self_check() asserts it against the same table.
SPECIAL_FORMATS = {
    "rules-diff.lua": "rules-diff: 7 passed, 7 failed (14 checks)",
}

# The line run.js prints when the Lua chunk threw. It is kept for the
# diagnostic: the guard quotes it so a reader sees WHY the suite stopped.
RUN_ERROR = re.compile(r"^RUN error: ")


def is_end_line(line):
    """True when `line` is one of the suites' own end-of-suite summaries."""
    line = line.strip()
    return any(p.match(line) for p in END_PATTERNS)


def end_line(out):
    """The suite's summary line, or '' when the run never printed one."""
    lines = (out or "").splitlines()
    for line in reversed(lines):
        if is_end_line(line):
            return line.strip()
    return ""


def complete(out):
    """(True, the summary line) when the suite finished; (False, why not).

    "Finished" means the suite printed one of its end-of-suite summaries AND no
    PASS/FAIL line followed it. A runner that stops mid-suite never reaches the
    summary, so the answer is False however many PASS lines it managed -- which
    is the whole point. Trailing non-scoring lines are allowed (run.js prints
    `RUN error: <suite> failures: N` AFTER a suite that failed on its own FAILs;
    that run finished and its FAILs are real evidence).
    """
    lines = (out or "").splitlines()
    idx = None
    for i in range(len(lines) - 1, -1, -1):
        if is_end_line(lines[i]):
            idx = i
            break
    if idx is None:
        last = end_line(out) or (lines[-1].strip() if lines else "")
        return (False, "no end-of-suite summary in %d output line(s) (last: %r)"
                % (len(lines), (last or "")[:90]))
    tail = [l for l in lines[idx + 1:] if l.startswith("PASS") or l.startswith("FAIL")]
    if tail:
        return (False, "%d PASS/FAIL line(s) after the summary %r"
                % (len(tail), lines[idx].strip()[:70]))
    return (True, lines[idx].strip())


def is_complete(out):
    """True when the suite reached its own end line -- the boolean half of complete().

    This is the ONLY reader of complete()'s verdict that a runner should call.
    `complete()` answers a `(ok, detail)` tuple, and a tuple is always truthy, so
    `if not mutguard.complete(text):` is dead code that never fires: that exact
    slip left mutate-qm195.py / mutate-qm196.py scoring a partial death as
    SURVIVED (QM-253 review round 1). test-mutguard.py refuses a registered
    runner that calls complete() directly, so the trap cannot come back.
    """
    return complete(out)[0]


def _count(out, prefix):
    return sum(1 for line in (out or "").splitlines() if line.startswith(prefix))


def guard_out(proc):
    """guard() a CompletedProcess whose stdout+stderr the runner would concatenate.

    The suite's own name is read off the argv (`.../run.js <addon> harness.lua
    <suite>`) so the diagnostic names it without every runner passing it twice.
    Bytes output is decoded, because a bytes result would make the runner's own
    `startswith("PASS")` raise instead of scoring.
    """
    out = _text(getattr(proc, "stdout", "")) + _text(getattr(proc, "stderr", ""))
    suite = None
    args = getattr(proc, "args", None)
    if isinstance(args, (list, tuple)) and args:
        suite = str(args[-1]).replace("\\", "/").rsplit("/", 1)[-1]
    return guard(out, suite)


def _text(value):
    if isinstance(value, bytes):
        return value.decode("utf-8", "replace")
    return value or ""


def guard(out, suite=None):
    """QM-253: return `out` untouched when its suite reached its end line.

    Otherwise return ONE `RUN error:` line (a truncated run has no scoreable
    PASS/FAIL evidence) naming the suite, the discarded PASS lines and the
    error run.js reported. Every registered runner calls this immediately after
    it captures a suite's output, so the runner's existing INVALID branch fires
    instead of SURVIVED/CAUGHT.
    """
    out = _text(out)
    ok, detail = complete(out)
    if ok:
        return out
    name = suite or "the suite"
    passes = _count(out, "PASS")
    fails = _count(out, "FAIL")
    why = ""
    for line in (out or "").splitlines():
        if RUN_ERROR.match(line):
            why = " -- run.js said: " + line[len("RUN error: "):].strip()
            break
    if not why:
        why = " -- " + detail
    return ("RUN error: QM-253 truncated run: %s stopped before its end line "
            "(discarded %d PASS / %d FAIL)%s" % (name, passes, fails, why))


# ---------------------------------------------------------------- self-check
# A summary is a print/out call whose format string carries a %d count and one of
# the summary words. Anything else in a suite (a `PASS`/`FAIL` debug line) is not
# a candidate: only the LAST such call is the suite's end line.
SUMMARY_PRINT = re.compile(
    r"(?:print|out)\(\s*\(*\s*\"[^\"]*(?:%d[^\"]*(?:passed|failure\(s\)|PASS|FAIL|checks|failed)"
    r"|(?:passed|failure\(s\)|PASS|FAIL|checks|failed)[^\"]*%d)[^\"]*\"")

# Not suites: probe/synthesis inputs with no run() and no summary (they are read
# by other tools, never scored). Listed so the exception is a decision.
NOT_A_SUITE = {"upvalues-synth.lua"}


def summary_sample(harness_dir, suite):
    """A green end line for `suite`, derived from the suite's own source.

    Used by self_check() (does the table recognise every shipped format?) and by
    test-mutguard.py (what does a COMPLETE run of this suite print?). Returns
    None when the file prints no recognisable summary.
    """
    import os

    if suite in SPECIAL_FORMATS:
        return SPECIAL_FORMATS[suite]
    path = os.path.join(harness_dir, suite)
    if not os.path.isfile(path):
        return None
    with open(path, encoding="utf-8") as fh:
        text = fh.read()
    hits = [ln.strip() for ln in text.splitlines() if SUMMARY_PRINT.search(ln)]
    if not hits:
        return None
    fmt = re.search(r"\"([^\"]*%d[^\"]*)\"", hits[-1])
    if not fmt:
        return None
    raw = fmt.group(1).replace("\\n", "\n").strip()
    counts = [1, 0, 0, 0]
    parts = []
    idx = 0
    while "%d" in raw:
        before, _, raw = raw.partition("%d")
        parts.append(before)
        parts.append(str(counts[idx] if idx < len(counts) else 0))
        idx += 1
    parts.append(raw)
    sample = "".join(parts)
    return sample.splitlines()[-1] if sample else None


def self_check(harness_dir):
    """Every suite that prints a summary must print one this module recognises.

    Returns a list of problems (empty = the table covers the harness). A suite
    with NO summary is reported too: a run of it can never be scored, so the
    exception belongs in NOT_A_SUITE by name, not in a silent skip.
    """
    import glob
    import os

    problems = []
    for path in sorted(glob.glob(os.path.join(harness_dir, "*.lua"))):
        name = os.path.basename(path)
        if name == "harness.lua" or name in NOT_A_SUITE:
            continue
        sample = summary_sample(harness_dir, name)
        if sample is None:
            problems.append("%s prints no end-of-suite summary (a run of it can never be scored)"
                            % name)
            continue
        if not is_end_line(sample):
            problems.append("%s: unrecognised summary %r" % (name, sample[:90]))
    return problems
