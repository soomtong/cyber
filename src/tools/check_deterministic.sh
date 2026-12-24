#!/bin/sh
# Checks that compiling the same source twice gives the same bytecode: the same instructions, registers and function
# ids, with the functions in the same order.
# usage: check_deterministic.sh [cyber] [file.cy ...]   (default: zig-out/bin/cyber, every script in examples/)
#
# Two processes compile each script. An address differs per process and a constant can hold one, so a number of 10 to 15
# digits is not compared. A map with pointer keys that the compiler iterates shows here: its order comes from the
# addresses (docs/study/05-vm-runtime.md).
root=$(cd "$(dirname "$0")/../.." && pwd)

# Compiles one script twice. Called by xargs below.
if [ "$1" = --one ]; then
  cyber=$2 tmp=$3 file=$4
  name=$(basename "$file" .cy).$$
  mask='s/(^|[^0-9])[0-9]{10,15}([^0-9]|$)/\1N\2/g'
  for i in 1 2; do
    "$cyber" compile "$file" > "$tmp/$name.$i" 2>&1 || { echo "$file does not compile:"; tail -5 "$tmp/$name.$i"; exit 1; }
    # Twice: two addresses with one character between them do not both match in one pass.
    LC_ALL=C sed -E -e "$mask" -e "$mask" "$tmp/$name.$i" > "$tmp/$name.$i.norm" || exit 1
  done
  grep -q '^--start$' "$tmp/$name.1.norm" || { echo "$file: \`cyber compile\` printed no bytecode"; exit 1; }
  cmp -s "$tmp/$name.1.norm" "$tmp/$name.2.norm" && exit 0
  echo "$file compiles to different bytecode each time:"
  diff "$tmp/$name.1.norm" "$tmp/$name.2.norm" | head -10
  exit 1
fi

cyber=$root/zig-out/bin/cyber
[ $# -gt 0 ] && { cyber=$1; shift; }
[ $# -gt 0 ] || set -- "$root"/examples/*.cy
[ -x "$cyber" ] || { echo "cannot run $cyber"; exit 1; }
tmp=$(mktemp -d) || exit 1
trap 'rm -rf "$tmp"' EXIT
jobs=$(getconf _NPROCESSORS_ONLN 2>/dev/null || echo 2)
printf '%s\0' "$@" | xargs -0 -n 1 -P "$jobs" sh "$0" --one "$cyber" "$tmp" || exit 1
echo "$# scripts compile to the same bytecode twice"
