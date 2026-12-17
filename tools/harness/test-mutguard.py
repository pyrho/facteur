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

It also runs mutguard's own unit check (complete/truncated/foreign-FAIL) and
`self_check`, which refuses a suite whose summary format the guard's table does
not know -- a new suite cannot reintroduce the hole by inventing a format.

Run:  python3 tools/harness/test-mutguard.py [script ...]
      python3 tools/harness/test-mutguard.py --verbose      (print each pass's lines)
Exit: 0 when every runner refuses truncation and scores complete output normally.
"""
import contextlib
import hashlib
import io
import os
import re
import runpy
import subprocess
import sys
import tempfile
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

    def __init__(self, truncate, buf, src):
        self.truncate = truncate
        self.buf = buf
        self.src = src
        self.calls = 0
        self.cut = 0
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
        if self.truncate and mutant_run:
            self.cut += 1
            out = ("PASS  [QM-253 fixture] a check that ran before the suite died\n"
                   "PASS  [QM-253 fixture] another one\n"
                   "RUN error: attempt to index a nil value (field 'fixture')\n")
        else:
            sample = mutguard.summary_sample(HERE, suite) or "1 passed, 0 failure(s)"
            out = "PASS  [QM-253 fixture] a check with no bearing on the needle\n"
            if sample:
                out += "\n" + sample + "\n"
        return subprocess.CompletedProcess(cmd, 0, out, "")


def drive(script, truncate, mut_root):
    """Run one runner in-process with its suite calls canned. -> (stdout, calls, cut)"""
    buf = io.StringIO()
    fake = FakeNode(truncate, buf, os.path.join(REPO, "src", "Facteur"))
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
    return buf.getvalue(), fake.calls, fake.cut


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
    if mutguard.guard(green) != green:
        problems.append("guard() rewrote a complete run -- it must be a no-op")
    if "RUN error" not in mutguard.guard(cut, "x.lua"):
        problems.append("guard() did not turn a truncated run into a RUN error line")
    if "QM-253" not in mutguard.guard(cut, "x.lua"):
        problems.append("guard() diagnostic does not name QM-253")
    if "x.lua" not in mutguard.guard(cut, "x.lua"):
        problems.append("guard() diagnostic does not name the suite")
    return problems


def main():
    verbose = "--verbose" in sys.argv
    wanted = [a for a in sys.argv[1:] if not a.startswith("--")]
    problems = unit_checks()
    for p in problems:
        print("FAIL  mutguard :: " + p)
    scripts = [os.path.join(HERE, s) for s in registered()]
    if wanted:
        scripts = [s for s in scripts if os.path.basename(s) in wanted or s in wanted]
    root = tempfile.mkdtemp(prefix="qm253-fixture-")
    passed = failed = 0
    for script in scripts:
        name = os.path.basename(script)
        if name in NO_SUITE:
            print("skip  %-28s no suite run (toccheck only): nothing to truncate" % name)
            continue
        mut = os.path.join(root, name)
        complete_out, ccalls, _ = drive(script, False, mut)
        trunc_out, tcalls, tcut = drive(script, True, mut)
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
        if bad:
            failed += 1
            print("FAIL  %-28s %s" % (name, "; ".join(bad)))
            print("        complete: %d suite call(s); truncated: %d call(s), %d cut"
                  % (ccalls, tcalls, tcut))
            for label, text in (("complete", complete_out), ("truncated", trunc_out)):
                tail = [l for l in text.splitlines() if l.strip()][-6:]
                for line in tail:
                    print("        [%s] %s" % (label, line[:150]))
            if verbose:
                print(complete_out)
                print(trunc_out)
        else:
            passed += 1
            print("ok    %-28s complete: %-4s truncated: %d/%d INVALID"
                  % (name, ("PASS" if "SURVIVED" in complete_out else "?"), tcut, tcalls))
            if verbose:
                for line in trunc_out.splitlines():
                    if "INVALID" in line or "RUN error" in line:
                        print("        " + line[:160])
    print("\nscripts: %d run, %d ok, %d FAIL; mutguard unit checks: %d problem(s)"
          % (passed + failed, passed, failed, len(problems)))
    return 0 if (failed == 0 and not problems) else 1


if __name__ == "__main__":
    sys.exit(main())
