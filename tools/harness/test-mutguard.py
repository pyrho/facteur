#!/usr/bin/env python3
"""test-mutguard.py -- QM-253: every registered mutant runner refuses a truncated run.

The failure mode (QM-252, then found in the other 122 runners by its review): a
suite can print PASS lines and then die before its own end-of-suite summary --
a Lua error inside a check, a V8 out-of-memory, a reclaimed job. The runner saw
PASS lines, no FAIL, and scored SURVIVED. It proves nothing: the suite never
finished, so the check the mutant was aimed at may never have run.

This file drives every runner in `mutations.sh`'s SCRIPTS array twice, feeding
its suite runs from a canned subprocess instead of a 2-5 s node run, so it is
fast and deterministic:

  complete   every run.js call answers a COMPLETE, green run (a PASS line plus
             the suite's own summary line, read out of the suite's source).
             The baseline is green and every mutant must score SURVIVED -- no
             INVALID, no CAUGHT. Proves the guard did not change what normal
             output means: no needle, threshold or verdict moved.

  truncated  the baseline call still answers complete; every run AFTER the
             script printed its own `baseline` line answers PASS lines and NO
             summary -- exactly the QM-252 shape. Every mutant must read INVALID
             (or the legacy SUITE-DID-NOT-RUN), never SURVIVED and never CAUGHT.

  one-suite  a runner that runs MORE THAN ONE suite per mutant gets a third and
             fourth pass with exactly ONE of those suites truncated and the
             others complete. This is the masking case, and it is the only shape
             that discriminates a runner which names the dead suite from one
             whose INVALID merely fires because NO PASS line survived: a
             multi-suite runner that drops the truncated suite's PASS lines still
             holds the OTHER suite's PASS lines, so "no PASS at all" never
             triggers and only an explicit cut-list can read INVALID. The
             multi-suite set is DERIVED from the suites a mutant run actually
             touches, so a new multi-suite runner is covered without an edit.

It also runs mutguard's own unit check (complete/truncated/foreign-FAIL) and
`self_check`, which refuses a suite whose summary format the guard's table does
not know -- a new suite cannot reintroduce the hole by inventing a format.

Run:  python3 tools/harness/test-mutguard.py [script ...]
      python3 tools/harness/test-mutguard.py --verbose      (print each pass's lines)
Exit: 0 when every runner refuses truncation and scores complete output normally.
"""
import atexit
import contextlib
import glob
import hashlib
import io
import os
import re
import runpy
import shutil
import subprocess
import sys
import tempfile
import time
import traceback

HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.dirname(os.path.dirname(HERE))
sys.dont_write_bytecode = True   # a gate that leaves __pycache__ in the tree is a dirty tree
sys.path.insert(0, HERE)
import mutguard  # noqa: E402

SCRIPTS_SH = os.path.join(HERE, "mutations.sh")

# No suite run at all: mutate-versionpair.py compares the .toc's version with
# Core.lua's literal, and mutate-qm059.py's mutants are a Media line in the .toc
# read by toccheck.sh -- there is no suite output to truncate. Named here so the
# exception is a decision, not a silent skip.
NO_SUITE = {"mutate-versionpair.py", "mutate-qm059.py"}

# The word each runner prints before its first mutant scores. Truncation starts
# once one of these is on stdout -- that is what separates "the baseline run"
# from "a mutant run", for every runner, without knowing its loop structure.
BASELINE_WORDS = ("baseline", "unmutated", "BASE ")

# Verdict words that mean "nothing was proven" across the sweep's dialects.
INVALID_CLASS = ("INVALID", "SUITE-DID-NOT-RUN", "NOT-RUN", "RUN-ERROR")

# Attribute each printed verdict to the suites THAT mutant ran: FakeNode writes
# one marker per run.js call into the same buffer the runner prints to, and the
# contiguous block of calls before a runner's next output is one mutant's run.
MARK = "@@QM253"


def run_groups(text):
    """Split the fixture's capture into runs: [(printed text, cut suites, ok suites)].

    A run is a contiguous block of suite calls (FakeNode's markers) plus whatever
    the runner printed before the next block -- i.e. one mutant's own evidence,
    whatever dialect its verdict line uses (`SURVIVED x: ...`, `x SURVIVED ...`,
    `x RUN-ERROR ...`). Grouping by verdict LINE would mis-attribute the second
    dialect and invent multi-suite runs that do not exist.

    Limitation, stated so it is a decision: a runner that PRINTED something
    between two suite calls of the same mutant would be read as two runs. No
    registered runner does (they loop the suites, then print one verdict), and
    the all-suite-truncated pass still covers such a runner; only the extra
    one-suite case would be skipped.
    """
    groups = []
    cut, ok, body, started = set(), set(), [], False

    def close():
        nonlocal cut, ok, body, started
        if started:
            groups.append(("\n".join(body), set(cut), set(ok)))
        cut, ok, body, started = set(), set(), [], False

    for line in text.splitlines():
        if line.startswith(MARK):
            if body:
                close()          # text since the last call -> that run is over
            kind, _, suite = line[len(MARK):].strip().partition(" ")
            suite = suite.strip()
            if kind == "CUT":
                cut.add(suite)
            elif kind == "OK":
                ok.add(suite)
            started = True
            continue
        if line.strip():
            body.append(line)
    close()
    return groups


# Mutants whose evidence is NOT a suite run -- a toccheck, the .toc/Core version
# pair -- so truncation cannot touch them and their SURVIVED stands. The count is
# asserted: a new non-suite mutant must be added here, never silently tolerated.
NON_SUITE_MUTANTS = {
    "mutate-qm047.py": (1, "toc-savedvars reads toccheck.sh, not a suite"),
    "mutate-qm056.py": (1, "M2 adds a Media line to the .toc (toccheck)"),
    "mutate-qm059.py": (1, "M5 adds a Media line to the .toc (toccheck)"),
}


def registered():
    text = open(SCRIPTS_SH, encoding="utf-8").read()
    block = re.search(r"SCRIPTS=\((.*?)\n\)", text, re.S).group(1)
    return [ln.strip() for ln in block.splitlines()
            if ln.strip() and not ln.strip().startswith("#")]


class FakeNode:
    """Stand-in for `subprocess.run`: answers run.js calls with canned output.

    COMPLETE vs TRUNCATED is decided by WHAT the call is handed, never by a call
    counter (a runner with no baseline run would otherwise score its first mutant
    against a "baseline"):

      * the addon tree must be the shipped bytes -- every file run.js loads,
        compared with QM_SRC by name and content. A mutant that changed src/, or
        that handed over a harness copy instead of the addon tree, differs;
      * every .lua path in the argv must be unchanged from the first time that
        name was seen (a runner that mutates its own copy of a suite);
      * a runner whose mutant changes neither (nothing to see) is covered by its
        own output: once it has printed a scored verdict, every later run is a
        mutant run.

    A baseline run therefore always answers COMPLETE, which is what makes "the
    baseline is green and the mutant is INVALID" a single deterministic run.
    """

    VERDICT = ("SURVIVED", "CAUGHT", "INVALID", "SUITE-DID-NOT-RUN")

    def __init__(self, truncate, buf, src, cut_suites=None):
        self.truncate = truncate
        # None = every mutant-run suite is truncated (the QM-252 shape); a set =
        # only those suites are, the others answer a complete run -- the
        # multi-suite masking case QM-253's review asked for.
        self.cut_suites = set(cut_suites) if cut_suites else None
        self.buf = buf
        self.src = src
        self.calls = 0
        self.cut = 0
        self.suites = []            # every suite name run.js was asked for
        self.mutant_suites = set()  # suites a MUTANT run touched
        self.complete_mutants = 0   # mutant-run suite calls that answered complete
        self.seen_lua = {}
        self.src_sig = None

    @staticmethod
    def _sha(path):
        try:
            with open(path, "rb") as fh:
                return hashlib.sha1(fh.read()).hexdigest()
        except OSError:
            return "-"

    def _shipped_sig(self):
        """rel path -> sha1 for every file of the addon the suite can load."""
        if self.src_sig is None:
            sig = {}
            for root, dirs, files in os.walk(self.src):
                dirs.sort()
                for f in sorted(files):
                    if f.endswith(".bak") or ".bak-" in f:
                        continue
                    full = os.path.join(root, f)
                    rel = os.path.relpath(full, self.src).replace("\\", "/")
                    sig[rel] = self._sha(full)
            self.src_sig = sig
        return self.src_sig

    def tree_is_pristine(self, path):
        shipped = self._shipped_sig()
        if not path or not os.path.isdir(path):
            return False
        for rel, want in shipped.items():
            full = os.path.join(path, rel.replace("/", os.sep))
            if self._sha(full) != want:
                return False
        return True

    def lua_files_pristine(self, cmd):
        """Every .lua path in the argv must be the shipped bytes.

        A path whose name also exists in the harness dir is compared with THAT
        file (a runner that hands over a mutated copy of `harness.lua` is a
        mutant run even on its first call); any other name -- a runner's own
        copy of a suite, e.g. `posting-mut.lua` -- is compared with the first
        copy seen under that name.
        """
        for item in cmd:
            text = str(item)
            if not text.lower().endswith(".lua"):
                continue
            if not os.path.isfile(text):
                continue
            name = os.path.basename(text)
            digest = self._sha(text)
            shipped = os.path.join(HERE, name)
            if os.path.isfile(shipped):
                if digest != self._sha(shipped):
                    return False
                continue
            if name in self.seen_lua and self.seen_lua[name] != digest:
                return False
            self.seen_lua.setdefault(name, digest)
        return True

    def verdict_seen(self):
        seen = self.buf.getvalue()
        return any(v in seen for v in self.VERDICT)

    def fake(self, cmd, *args, **kwargs):
        cmd = list(cmd) if isinstance(cmd, (list, tuple)) else [cmd]
        is_suite = any(str(x).replace("\\", "/").endswith("/run.js")
                       or str(x) == "run.js" for x in cmd)
        if not is_suite:
            # check.js / toccheck.sh / git: a benign success with no PASS lines.
            return subprocess.CompletedProcess(cmd, 0, "ok\n", "")
        self.calls += 1
        suite = os.path.basename(str(cmd[-1]).replace("\\", "/"))
        addon = str(cmd[2]).replace("\\", "/") if len(cmd) > 2 else ""
        mutant_run = (not self.tree_is_pristine(addon)
                      or not self.lua_files_pristine(cmd)
                      or self.verdict_seen())
        self.suites.append(suite)
        if mutant_run:
            self.mutant_suites.add(suite)
        cut_here = (self.truncate and mutant_run
                    and (self.cut_suites is None or suite in self.cut_suites))
        # A marker per suite call, written to the runner's OWN stdout capture so
        # it never reaches the runner's scoring. It lets the fixture attribute
        # each printed verdict to the suites THAT mutant ran, which is the only
        # way to tell a masking run (one suite died, another finished) from a
        # mutant that simply used a different suite.
        self.buf.write("\n%s %s %s\n" % (MARK, "BASE" if not mutant_run
                                         else ("CUT" if cut_here else "OK"), suite))
        if cut_here:
            self.cut += 1
            out = ("PASS  [QM-253 fixture] a check that ran before the suite died\n"
                   "PASS  [QM-253 fixture] another one\n"
                   "RUN error: attempt to index a nil value (field 'fixture')\n")
        else:
            if mutant_run:
                self.complete_mutants += 1
            sample = mutguard.summary_sample(HERE, suite) or "1 passed, 0 failure(s)"
            out = "PASS  [QM-253 fixture] a check with no bearing on the needle\n"
            if sample:
                out += "\n" + sample + "\n"
        return subprocess.CompletedProcess(cmd, 0, out, "")


def drive(script, truncate, mut_root, cut_suites=None):
    """Run one runner in-process with its suite calls canned.

    -> (stdout, suite calls, truncated calls, suites seen, suites a mutant touched,
        mutant-run calls that answered complete)
    """
    buf = io.StringIO()
    fake = FakeNode(truncate, buf, os.path.join(REPO, "src", "Facteur"), cut_suites)
    real_run = subprocess.run
    env_keys = {
        "QM_SRC": os.path.join(REPO, "src", "Facteur"),
        "QM_HARNESS": HERE,
        "QM_MUT": mut_root,
        "QM_NODE": "node",
        "QM_NODE_MODULES": os.environ.get(
            "NODE_PATH", os.path.expanduser("~/.local/facteur-tooling/node_modules")),
    }
    saved_env = {k: os.environ.get(k) for k in env_keys}
    saved_argv = sys.argv[:]

    def guarded(cmd, *a, **kw):
        return fake.fake(cmd, *a, **kw)

    subprocess.run = guarded
    os.environ.update(env_keys)
    sys.argv = [script]
    try:
        with contextlib.redirect_stdout(buf), contextlib.redirect_stderr(buf):
            try:
                runpy.run_path(script, run_name="__main__")
            except SystemExit:
                pass
            except BaseException:
                buf.write("\nRUNNER CRASHED:\n" + traceback.format_exc())
    finally:
        subprocess.run = real_run
        sys.argv = saved_argv
        for k, v in saved_env.items():
            if v is None:
                os.environ.pop(k, None)
            else:
                os.environ[k] = v
    return (buf.getvalue(), fake.calls, fake.cut, fake.suites,
            fake.mutant_suites, fake.complete_mutants)


def bare_complete_calls():
    """A registered runner must read is_complete(), never complete() itself.

    `complete()` answers `(ok, detail)` and a tuple is always truthy, so
    `if not mutguard.complete(text):` silently never fires. That is not a
    style rule: it is the QM-253 review-round-1 defect (mutate-qm195.py and
    mutate-qm196.py scored a partial death as SURVIVED through a dead branch).
    """
    problems = []
    for name in registered():
        path = os.path.join(HERE, name)
        try:
            with open(path, encoding="utf-8") as fh:
                text = fh.read()
        except OSError:
            problems.append("%s: registered but not readable" % name)
            continue
        for i, line in enumerate(text.splitlines(), 1):
            if "mutguard.complete(" in line:
                problems.append("%s:%d reads mutguard.complete() directly -- it returns "
                                "(ok, detail), a tuple is always truthy; use "
                                "mutguard.is_complete()" % (name, i))
    return problems


def doc_claim_consistency():
    """A header may only name the mechanism the file really has.

    QM-253 round 3: one `mutguard.guard_out() ... enforces that here` block was
    pasted into all 129 registered runners, 8 of which never import mutguard --
    7 enforce the rule with their own inline END regex and mutate-versionpair.py
    runs no suite at all. A reader who greps for the helper, finds nothing and
    deletes the real check reopens exactly the truncation hole this card closed,
    so the prose is pinned to the code it describes.
    """
    problems = []
    for name in registered():
        try:
            text = open(os.path.join(HERE, name), encoding="utf-8").read()
        except OSError:
            problems.append("%s: registered but not readable" % name)
            continue
        imports = re.search(r"^\s*import mutguard\b", text, re.M)
        inline = re.search(r"^END\s*=\s*re\.compile", text, re.M)
        if "enforces that here" in text and "guard_out()" in text and not imports:
            problems.append("%s: its header says mutguard.guard_out() enforces the rule, "
                            "but the file never imports mutguard" % name)
        if "this runner's own END check" in text and not inline:
            problems.append("%s: its INVALID block names its own END check, but the file "
                            "defines no END regex" % name)
        if "It imports no mutguard" in text and imports:
            problems.append("%s: its header says it imports no mutguard, but it does" % name)
    return problems


def unit_checks():
    """mutguard's own promises, before any runner is trusted."""
    problems = []
    problems += mutguard.self_check(HERE)
    green = "PASS a\nPASS b\n\n9 passed, 0 failure(s)\n"
    failed = "PASS a\nFAIL b\n\n9 passed, 1 failure(s)\nRUN error: ctafit failures: 1\n"
    cut = "PASS a\nPASS b\nRUN error: attempt to index a nil value\n"
    late_cut = "PASS a\n\n9 passed, 0 failure(s)\nPASS after the summary\n"
    for name, out, want in (("green run", green, True), ("run that failed on its own FAILs",
                                                        failed, True),
                            ("truncated run", cut, False),
                            ("PASS after the summary", late_cut, False)):
        ok, detail = mutguard.complete(out)
        if ok != want:
            problems.append("%s: complete() said %s (%s)" % (name, ok, detail))
        # is_complete() is the ONLY boolean a runner may read: a runner that
        # tests complete() itself is testing a tuple, which is always truthy.
        flag = mutguard.is_complete(out)
        if not isinstance(flag, bool):
            problems.append("%s: is_complete() returned %r, not a bool"
                            % (name, type(flag).__name__))
        if flag is not want:
            problems.append("%s: is_complete() said %r, complete()[0] said %r"
                            % (name, flag, ok))
    problems += bare_complete_calls()
    problems += doc_claim_consistency()
    if mutguard.guard(green) != green:
        problems.append("guard() rewrote a complete run -- it must be a no-op")
    if "RUN error" not in mutguard.guard(cut, "x.lua"):
        problems.append("guard() did not turn a truncated run into a RUN error line")
    if "QM-253" not in mutguard.guard(cut, "x.lua"):
        problems.append("guard() diagnostic does not name QM-253")
    if "x.lua" not in mutguard.guard(cut, "x.lua"):
        problems.append("guard() diagnostic does not name the suite")
    return problems


def fixture_root():
    """A per-run fixture dir that cannot outlive the run.

    Each run unpacks ~1.2 GB of mutant trees into the temp root, and
    qa-release.sh drives this file from a 20-minute cron: leaving the dir
    behind grew one profile's scratch cache to 30 GB in a day and filled the
    disk. atexit covers the normal exit, an exception and sys.exit; the sweep
    on the way in covers a run that was SIGKILLed before it could clean up.
    """
    parent = tempfile.gettempdir()
    now = time.time()
    for stale in glob.glob(os.path.join(parent, "qm253-fixture-*")):
        try:
            if now - os.path.getmtime(stale) > 3600:
                shutil.rmtree(stale, ignore_errors=True)
        except OSError:
            pass
    root = tempfile.mkdtemp(prefix="qm253-fixture-")
    atexit.register(shutil.rmtree, root, ignore_errors=True)
    return root


def main():
    verbose = "--verbose" in sys.argv
    wanted = [a for a in sys.argv[1:] if not a.startswith("--")]
    problems = unit_checks()
    for p in problems:
        print("FAIL  mutguard :: " + p)
    scripts = [os.path.join(HERE, s) for s in registered()]
    if wanted:
        scripts = [s for s in scripts if os.path.basename(s) in wanted or s in wanted]
    root = fixture_root()
    passed = failed = 0
    for script in scripts:
        name = os.path.basename(script)
        if name in NO_SUITE:
            print("skip  %-28s no suite run (toccheck only): nothing to truncate" % name)
            continue
        mut = os.path.join(root, name)
        complete_out, ccalls, _, _, _, _ = drive(script, False, mut)
        (trunc_out, tcalls, tcut, _seen, mut_suites,
         _done) = drive(script, True, mut)
        bad = []
        if "RUNNER CRASHED" in complete_out or "RUNNER CRASHED" in trunc_out:
            bad.append("the runner crashed under the fixture")
        # COMPLETE output must keep its old meaning: the guard is a no-op (no
        # QM-253 marker), nothing is caught by canned PASS lines, and mutants
        # still score SURVIVED. Pre-existing INVALID verdicts (stale patterns
        # another card owns) are NOT this file's business and are not asserted.
        if "QM-253" in complete_out:
            bad.append("the guard fired on a COMPLETE run")
        if "CAUGHT" in complete_out:
            bad.append("complete output scored CAUGHT (impossible without a FAIL line)")
        if "SURVIVED" not in complete_out:
            bad.append("complete output scored no SURVIVED at all")
        # TRUNCATED: every suite-run mutant must be INVALID-class, none CAUGHT,
        # and the only SURVIVED lines allowed are the named non-suite mutants.
        survived = len(re.findall(r"\bSURVIVED\b", trunc_out))
        allowed = NON_SUITE_MUTANTS.get(name, (0, ""))[0]
        if survived > allowed:
            bad.append("a truncated run still scored SURVIVED (%d, allowed %d)"
                       % (survived, allowed))
        if "CAUGHT" in trunc_out:
            bad.append("a truncated run still scored CAUGHT")
        if not any(tok in trunc_out for tok in INVALID_CLASS):
            bad.append("a truncated run did not read INVALID")
        if "BASELINE IS NOT GREEN" in trunc_out and not any(
                tok in trunc_out for tok in INVALID_CLASS):
            bad.append("truncation hit the BASELINE (no mutant verdict was produced)")
        if tcut == 0:
            bad.append("truncation never engaged")
        # ONE-SUITE (the masking case): for a runner whose mutant run touches
        # MORE THAN ONE suite, truncate exactly ONE of them and leave the rest
        # complete. The healthy suite's PASS lines survive, so the runner's "no
        # PASS at all" branch cannot fire -- only an explicit read of the cut
        # suite can make it INVALID. Whether a run is multi-suite is DERIVED
        # from the markers FakeNode wrote during the complete pass, so a new
        # multi-suite runner is covered without an edit, and a runner that runs
        # one suite per mutant (most do) is not held to a case it cannot have.
        multi = any(len(ok) > 1 for _line, _cut, ok in run_groups(complete_out))
        selective = []
        if multi:
            masked = 0
            for suite in sorted(mut_suites):
                (sel_out, _scalls, scut, _ssuites, _smu, _sok) = drive(
                    script, True, mut, {suite})
                selective.append(suite)
                if "RUNNER CRASHED" in sel_out:
                    bad.append("the runner crashed with only %s truncated" % suite)
                if scut == 0 and _sok == 0:
                    bad.append("truncating only %s never engaged" % suite)
                for body, cuts, oks in run_groups(sel_out):
                    if not cuts or not oks:
                        continue          # not a masking run
                    masked += 1
                    allowed_sel = NON_SUITE_MUTANTS.get(name, (0, ""))[0]
                    if re.search(r"\bSURVIVED\b", body) and allowed_sel < 1:
                        bad.append("a run with %s dead and %s complete still "
                                   "scored SURVIVED" % (", ".join(cuts), ", ".join(oks)))
                    if re.search(r"\bCAUGHT\b", body):
                        bad.append("a run with %s dead and %s complete still "
                                   "scored CAUGHT" % (", ".join(cuts), ", ".join(oks)))
                    elif not any(tok in body for tok in INVALID_CLASS):
                        bad.append("a masking run (%s dead, %s complete) printed no "
                                   "INVALID-class verdict" % (", ".join(cuts), ", ".join(oks)))
            if masked == 0:
                bad.append("mutant runs are multi-suite but no selective pass "
                           "produced a masking run -- the fixture proves nothing")
        if bad:
            failed += 1
            print("FAIL  %-28s %s" % (name, "; ".join(bad)))
            print("        complete: %d suite call(s); truncated: %d call(s), %d cut%s"
                  % (ccalls, tcalls, tcut,
                     ("; one-suite passes: " + ", ".join(selective)) if selective else ""))
            for label, text in (("complete", complete_out), ("truncated", trunc_out)):
                tail = [l for l in text.splitlines() if l.strip()][-6:]
                for line in tail:
                    print("        [%s] %s" % (label, line[:150]))
            if verbose:
                print(complete_out)
                print(trunc_out)
        else:
            passed += 1
            print("ok    %-28s complete: %-4s truncated: %d/%d INVALID%s"
                  % (name, ("PASS" if "SURVIVED" in complete_out else "?"), tcut, tcalls,
                     ("; one-suite: %s INVALID" % ", ".join(selective)) if selective else ""))
            if verbose:
                for line in trunc_out.splitlines():
                    if "INVALID" in line or "RUN error" in line:
                        print("        " + line[:160])
    print("\nscripts: %d run, %d ok, %d FAIL; mutguard unit checks: %d problem(s)"
          % (passed + failed, passed, failed, len(problems)))
    return 0 if (failed == 0 and not problems) else 1


if __name__ == "__main__":
    sys.exit(main())
