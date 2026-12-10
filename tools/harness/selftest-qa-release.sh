#!/bin/bash
# selftest-qa-release.sh -- QM-207: pin the release gate's own words.
#
# The defect this covers: `qa-release.sh --fast REF` ran 58 of 110 mutation scripts and its
# verdict line said plain `GO`, so a subset read as a whole inventory, and the report the gate
# claims to write was unreachable on some paths (a publish block sat after `exit 0`). A gate
# that cannot say what it did NOT run cannot be trusted with a tag.
#
# How it pins, without a 30-minute sweep: qa-release.sh grows a `--fixture DIR` seam (the same
# idea as prunecheck.sh's `--deploy PATH`). DIR holds four stubs -- countall, compile51,
# toccheck, ensure-tooling -- and a mutations stub that answers `--list` and `--changed REF`
# from the REAL mutations.sh (so the selection numbers are the real ones for that ref) and
# returns a canned sweep result. Everything else -- the selection pre-flight, the subset guard,
# the verdict sentence, the report file, the exit code -- is qa-release.sh itself.
#
# Checks (each must pass or the pin exits 1):
#   [1] full run  : exit 0, report ends `VERDICT: GO -- sweep: full tier, M of M scripts`
#   [2] fast run  : exit 0, report ends `VERDICT: GO (FAST TIER — N-M scripts NOT run) ...`
#                   and the printed line matches `sweep: fast tier, N of M scripts` with the
#                   REAL N and M for REF (independently computed here)
#   [3] gate red  : exit 1, report EXISTS and ends with a `VERDICT:` line (the early-exit path)
#   [4] sweep red : exit 1, report ends with `VERDICT: NO-GO` and still names the selection
#   [5] the fast report never claims a full sweep, and it prints the note sentence to paste
#
# Usage:  bash tools/harness/selftest-qa-release.sh [REF]
#   REF defaults to the newest tag whose selection is non-empty (so the pin exercises a real
#   subset, not a trivial 0 of M).
# Exit:   0 = every check passed; 1 = a check failed; 2 = the pin could not run.
set -u

HERE="$(cd "$(dirname "$0")" && pwd)"
REPO="$(cd "$HERE/../.." && pwd)"
cd "$REPO" || exit 2
REAL="$HERE"

pass=0
fail=0
P() { pass=$((pass + 1)); printf 'PASS  %s\n' "$*"; }
F() { fail=$((fail + 1)); printf 'FAIL  %s\n' "$*"; }
ok() { if eval "$2"; then P "$1"; else F "$1"; fi; }

M="$(bash "$HERE/mutations.sh" --list 2>/dev/null | wc -l | tr -d ' ')"
[ "${M:-0}" -gt 0 ] || { echo "FAIL mutations.sh --list printed nothing"; exit 2; }

REF="${1:-}"
if [ -z "$REF" ]; then
    # Newest tag whose selection is non-empty: a 0-of-M pin would not prove the count is real.
    for t in $(git tag --sort=-v:refname | head -8); do
        sel="$(MUTATIONS_DRY=1 bash "$HERE/mutations.sh" --changed "$t" 2>/dev/null | head -1)"
        n="${sel#fast tier: }"; n="${n%% of *}"
        case "$n" in ''|*[!0-9]*) continue ;; esac
        if [ "$n" -gt 0 ]; then REF="$t"; break; fi
    done
    [ -n "$REF" ] || REF="$(git tag --sort=-v:refname | head -1)"
fi
[ -n "$REF" ] || { echo "FAIL no git ref to select against (pass one as \$1)"; exit 2; }

SEL="$(MUTATIONS_DRY=1 bash "$HERE/mutations.sh" --changed "$REF" 2>/dev/null | head -1)"
N="${SEL#fast tier: }"; N="${N%% of *}"
SEL_M="${SEL#* of }"; SEL_M="${SEL_M%% *}"
case "$N$SEL_M" in ''|*[!0-9]*) echo "FAIL cannot parse the real selection: $SEL"; exit 2 ;; esac
[ "$SEL_M" = "$M" ] || { echo "FAIL selection says $SEL_M scripts, --list says $M"; exit 2; }
NOTRUN=$((M - N))
SENTENCE="FAST TIER — $NOTRUN scripts NOT run"
printf 'pin: ref=%s, the real selection is %s of %s scripts\n' "$REF" "$N" "$M"

# --- the fixture: four stubs, and a mutations stub that answers the real selection ----------
FIX_BASE="$REPO/scratch/qm207"
case "$FIX_BASE" in
    "$REPO"/scratch/qm207) : ;;
    *) echo "FAIL refusing to clear a scratch dir outside scratch/qm207: $FIX_BASE"; exit 2 ;;
esac
rm -rf "$FIX_BASE"
mkdir -p "$FIX_BASE/fix" "$FIX_BASE/run" || exit 2
FIX="$FIX_BASE/fix"

cat > "$FIX/ensure-tooling.sh" <<'EOF'
#!/bin/bash
exit 0
EOF

cat > "$FIX/countall.sh" <<'EOF'
#!/bin/bash
if [ "${QM207_GATE_RED:-0}" = 1 ]; then
    printf 'TOTAL ok=6048 fail=1\n' > "$2"
    printf 'FAIL  fixture-suite  [1] the stub gate is red on purpose\n'
else
    printf 'TOTAL ok=6049 fail=0\n' > "$2"
fi
exit 0
EOF

cat > "$FIX/compile51.sh" <<'EOF'
#!/bin/bash
echo "compile51: files=$1 ok=34 FAIL=0"
EOF

cat > "$FIX/toccheck.sh" <<'EOF'
#!/bin/bash
echo "OK fixture toc: 0.29.34, 34 files listed"
EOF

# The sweep stub: the SELECTION is real (delegated to the tree's own mutations.sh); only the
# sweep RESULT is canned. So a wrong count printed by qa-release.sh cannot pass this pin.
REAL_Q="$(printf '%s' "$REAL" | sed 's/[\\"]/\\&/g')"
cat > "$FIX/mutations.sh" <<EOF
#!/bin/bash
REAL="$REAL_Q"
for last in "\$@"; do : ; done
if [ "\${1:-}" = "--list" ]; then
    bash "\$REAL/mutations.sh" --list
    exit 0
fi
if [ "\${1:-}" = "--changed" ]; then
    ref="\${2:?--changed needs a ref}"
    sel="\$(MUTATIONS_DRY=1 bash "\$REAL/mutations.sh" --changed "\$ref" | head -1)"
    printf '%s\n' "\$sel"
    printf '  mutate-fixture.py\n'
    n="\${sel#fast tier: }"; n="\${n%% of *}"
    m="\${sel#* of }"; m="\${m%% *}"
    [ -n "\${MUTATIONS_DRY:-}" ] && exit 0
    case "\${QM207_SCENARIO:-go}" in
        invalid)
            printf 'FAIL  INVALID MUTANT  mutate-fixture.py -- 1 of 1 could not be applied or run (nothing proven by them):\n'
            printf 'mutations: %s scripts (FAST tier, SUBSET of %s selected by changes since %s: the full sweep runs async), caught=2, survived=0, invalid=1 -- FAIL\n' "\$n" "\$m" "\$ref"
            exit 1
            ;;
        *)
            printf 'note: swept %s scripts, 8 at a time, in 1s\n' "\$n"
            printf 'mutations: %s scripts (FAST tier, SUBSET of %s selected by changes since %s: the full sweep runs async), caught=7, survived=0, invalid=0\n' "\$n" "\$m" "\$ref"
            exit 0
            ;;
    esac
fi
m="\$(bash "\$REAL/mutations.sh" --list | wc -l | tr -d ' ')"
if [ "\${QM207_SCENARIO:-go}" = invalid ]; then
    printf 'mutations: %s scripts, caught=1, survived=0, invalid=2 -- FAIL\n' "\$m"
    exit 1
fi
printf 'note: swept %s scripts, 8 at a time, in 1s\n' "\$m"
printf 'mutations: %s scripts, caught=9, survived=0, invalid=0\n' "\$m"
exit 0
EOF
chmod +x "$FIX"/*.sh || exit 2

GATE="$REPO/tools/harness/qa-release.sh"
OUT="$FIX_BASE/run"

# --- [1] full run: GO, and the report ends on a full-tier verdict ---------------------------
bash "$GATE" --fixture "$FIX" --src "$REPO/src/Facteur" --out "$OUT/full" > "$OUT/full.stdout" 2>&1
rc=$?
ok "[1a] full run exits 0" "[ $rc -eq 0 ]"
ok "[1b] full report exists" "[ -s '$OUT/full.md' ]"
ok "[1c] full report ends: VERDICT: GO -- sweep: full tier, $M of $M scripts" \
   "tail -1 '$OUT/full.md' | grep -qE '^VERDICT: GO -- sweep: full tier, $M of $M scripts'"

# --- [2] fast run: GO, and it NAMES the selection and what it did not run -------------------
bash "$GATE" --fast "$REF" --fixture "$FIX" --src "$REPO/src/Facteur" --out "$OUT/fast" > "$OUT/fast.stdout" 2>&1
rc=$?
ok "[2a] fast run exits 0" "[ $rc -eq 0 ]"
ok "[2b] fast stdout prints: sweep: fast tier, $N of $M scripts" \
   "grep -qF 'sweep: fast tier, $N of $M scripts' '$OUT/fast.stdout'"
ok "[2c] fast report ends: VERDICT: GO ($SENTENCE) -- sweep: fast tier, $N of $M scripts selected by $REF" \
   "tail -1 '$OUT/fast.md' | grep -qF 'VERDICT: GO ($SENTENCE) -- sweep: fast tier, $N of $M scripts selected by $REF'"
ok "[2d] fast report prints the note sentence verbatim" \
   "grep -qF 'paste verbatim into notes/0.29.34-release.md: \`GO ($SENTENCE)\`' '$OUT/fast.md'"
ok "[2e] fast report states what was NOT run" \
   "grep -qF 'not run: $NOTRUN of $M scripts' '$OUT/fast.md'"
ok "[2f] fast report records the age of the whole-inventory evidence" \
   "grep -qE 'last full sweep: (NONE ON RECORD|this run|[0-9]{4}-)' '$OUT/fast.md'"

# --- [3] gate red: NO-GO happens BEFORE the sweep, and the report still lands ---------------
QM207_GATE_RED=1 bash "$GATE" --fast "$REF" --fixture "$FIX" --src "$REPO/src/Facteur" --out "$OUT/gate-red" > "$OUT/gate-red.stdout" 2>&1
rc=$?
ok "[3a] gate-red run exits 1" "[ $rc -eq 1 ]"
ok "[3b] gate-red report exists" "[ -s '$OUT/gate-red.md' ]"
ok "[3c] gate-red report ends with a VERDICT: line" "tail -1 '$OUT/gate-red.md' | grep -q '^VERDICT: NO-GO'"
ok "[3d] gate-red report says the sweep was not reached" "tail -1 '$OUT/gate-red.md' | grep -qF 'sweep: not reached'"

# --- [4] sweep red: NO-GO after the sweep, selection still named ----------------------------
QM207_SCENARIO=invalid bash "$GATE" --fast "$REF" --fixture "$FIX" --src "$REPO/src/Facteur" --out "$OUT/sweep-red" > "$OUT/sweep-red.stdout" 2>&1
rc=$?
ok "[4a] sweep-red run exits 1" "[ $rc -eq 1 ]"
ok "[4b] sweep-red report ends with VERDICT: NO-GO + the selection" \
   "tail -1 '$OUT/sweep-red.md' | grep -qF 'VERDICT: NO-GO' && tail -1 '$OUT/sweep-red.md' | grep -qF 'sweep: fast tier, $N of $M scripts selected by $REF'"

# --- [5] a --fast ref that selects nothing is a NO-GO, never a vacuous GO -------------------
bash "$GATE" --fast HEAD --fixture "$FIX" --src "$REPO/src/Facteur" --out "$OUT/zero" > "$OUT/zero.stdout" 2>&1
rc=$?
ok "[5a] zero-selection run exits 1 (a 0-of-M sweep proves nothing)" "[ $rc -eq 1 ]"
ok "[5b] zero-selection report ends VERDICT: NO-GO and names 0 of $M" \
   "tail -1 '$OUT/zero.md' | grep -qF 'VERDICT: NO-GO' && tail -1 '$OUT/zero.md' | grep -qF 'sweep: fast tier, 0 of $M scripts'"

# --- [6] the fast verdict must never read as a whole-inventory one --------------------------
ok "[6a] fast report never claims a full-tier sweep" "! grep -qF 'sweep: full tier' '$OUT/fast.md'"
ok "[6b] fast stdout verdict carries the counts on the VERDICT line" \
   "grep -E '^VERDICT: GO \(FAST TIER — ' '$OUT/fast.stdout' | grep -qF 'sweep: fast tier, $N of $M scripts'"

printf '\n%s passed, %s failed (ref=%s, %s of %s scripts)\n' "$pass" "$fail" "$REF" "$N" "$M"
[ "$fail" -eq 0 ] || exit 1
exit 0
