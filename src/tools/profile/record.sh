#!/bin/bash
# Records a Time Profiler trace of many runs of one cyber command and exports its time-profile table.
#
#   src/tools/profile/record.sh <cyber-bin> <out-dir> [runs] [-- cyber args...]
#
# Default: 500 runs of `compile examples/fmt.cy`. Writes <out-dir>/trace.trace and <out-dir>/profile.xml, then
# prints the inclusive and self sample counts of the cyber process (aggregate.py). One sample is 1 ms, so a count
# divided by the number of runs is ms per run. Build the binary with `-Dstrip=false` so the frames have names
# (docs/dev-notes.md "교차 시험 · 측정 요령"). Run from the repository root, with no other heavy work.
set -euo pipefail

if [ $# -lt 2 ] || [ ! -x "$1" ]; then
  echo "usage: $0 <cyber-bin> <out-dir> [runs] [-- cyber args...]" >&2
  exit 2
fi
BIN=$1
OUT=$2
shift 2
RUNS=500
if [ $# -gt 0 ] && [ "$1" != "--" ]; then
  RUNS=$1
  shift
fi
[ $# -gt 0 ] && [ "$1" = "--" ] && shift
ARGS=("$@")
[ ${#ARGS[@]} -eq 0 ] && ARGS=(compile examples/fmt.cy)

DIR=$(cd "$(dirname "$0")" && pwd)
mkdir -p "$OUT"
rm -rf "$OUT/trace.trace" "$OUT/profile.xml" "$OUT/profile.xml.pkl"

xctrace record --template 'Time Profiler' --all-processes --output "$OUT/trace.trace" >/dev/null 2>&1 &
REC=$!
sleep 3
for _ in $(seq "$RUNS"); do "$BIN" "${ARGS[@]}" >/dev/null 2>&1 || true; done
# Stop only the recorder this script started.
kill -INT "$REC"
wait "$REC" || true
sleep 2

xctrace export --input "$OUT/trace.trace" \
  --xpath '/trace-toc/run[@number="1"]/data/table[@schema="time-profile"]' > "$OUT/profile.xml"
python3 "$DIR/aggregate.py" "$OUT/profile.xml"
