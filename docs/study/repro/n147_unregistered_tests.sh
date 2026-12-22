#!/bin/sh
# N-147: behavior test files that no run.case names. Run from the repository root.
cd src/test && for f in $(fd -e cy . | sort); do rg -q -F "\"$f\"" ../behavior_test.zig || echo "$f"; done
