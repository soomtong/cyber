#!/bin/bash
# Measures the start-up, compile and body times of one cyber binary, for the stage checks of the MIR plan
# (docs/specs/2026-12-14-mid-ir-plan.md, step 0 and section 5).
#
#   src/tools/bench_baseline.sh <cyber-bin> <out-dir>
#
# Build the binary with ReleaseSafe. Run from the repository root. The results are:
# - <out-dir>/startup.txt: hyperfine -N -w 3 -r 30 for `print(1)`, `use os` + `print(1)`, and `cyber compile` of
#   examples/port_scanner.cy and examples/fmt.cy. <out-dir>/startup.json has the same results as JSON.
# - <out-dir>/body.txt: the median `time:` of six benches in src/test/bench (fib, for, string/index, heap, alloc,
#   fiber), from 15 runs (alloc: 5).
set -euo pipefail

if [ $# -ne 2 ] || [ ! -x "$1" ]; then
  echo "usage: $0 <cyber-bin> <out-dir>" >&2
  exit 2
fi
if [ ! -d src/test/bench ] || [ ! -f examples/fmt.cy ]; then
  echo "run from the repository root" >&2
  exit 2
fi
BIN=$(cd "$(dirname "$1")" && pwd)/$(basename "$1")
OUT=$2
mkdir -p "$OUT"
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
printf 'print(1)\n' > "$TMP/print1.cy"
printf 'use os\nprint(1)\n' > "$TMP/use_os.cy"

hyperfine -N -w 3 -r 30 --export-json "$OUT/startup.json" \
  "$BIN $TMP/print1.cy" "$BIN $TMP/use_os.cy" \
  "$BIN compile examples/port_scanner.cy" "$BIN compile examples/fmt.cy" > "$OUT/startup.txt" 2>&1 || {
  cat "$OUT/startup.txt" >&2
  exit 1
}

for b in fib/fib for/for string/index heap/heap alloc/alloc fiber/fiber; do
  n=15
  [ "$b" = alloc/alloc ] && n=5
  for _ in $(seq $n); do
    "$BIN" "src/test/bench/$b.cy" | sed -n 's/.*time: \([0-9.]*\).*/\1/p'
  done | sort -n | awk -v b="$b" -v n=$n '{a[NR]=$1} END {
    if (NR != n) { print b ": " NR " of " n " runs printed a time" > "/dev/stderr"; exit 1 }
    print b, a[int((NR+1)/2)]
  }'
done > "$OUT/body.txt"

cat "$OUT/body.txt"
grep -E 'Benchmark|Wall Time' "$OUT/startup.txt" | sed "s#$TMP/##; s#$BIN#cyber#"
