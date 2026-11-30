#!/bin/bash
# mutate-goldgraph.sh -- QM-026: run the mutant sweep against tools/harness/goldgraph.lua.
# Thin wrapper: the sweep itself is mutate-goldgraph.py (it applies each mutation with
# str.replace and refuses a pattern that no longer exists, which a sed loop cannot).
# Usage: bash tools/harness/mutate-goldgraph.sh [--keep]
HERE="$(cd "$(dirname "$0")" && pwd)"
exec python3 "$(cygpath -m "$HERE/mutate-goldgraph.py")" "$@"
