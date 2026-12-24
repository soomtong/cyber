#!/bin/sh
# Checks that an arm64 macOS build calls `memset`, `memcpy`, `memmove` and `memcmp` of the system.
# usage: check_system_mem.sh [cyber]   (default: zig-out/bin/cyber, an optimized build)
#
# Zig links its own runtime library (compiler_rt) as one object. When the code needs one function that the system does
# not have, such as the arithmetic of `f128`, the whole object is linked, and its slower `memset`, `memcpy`, `sin` or
# `exp` replace those of the system. In 0.5.16 this doubled the time of `s += 'x'` on a long string
# (docs/specs/2026-12-24-jit-plan.md).
#
# The script checks nothing elsewhere. An x86_64 macOS build always has compiler_rt, because Zig calls its
# `__zig_probe_stack` in a function with a large frame.
root=$(cd "$(dirname "$0")/../.." && pwd)
cyber=${1:-$root/zig-out/bin/cyber}
[ -x "$cyber" ] || { echo "cannot run $cyber"; exit 1; }
[ "$(uname)" = Darwin ] || { echo "skipped: not macOS"; exit 0; }
archs=$(lipo -archs "$cyber") || exit 1
[ "$archs" = arm64 ] || { echo "skipped: not an arm64 build"; exit 0; }

imports=$(nm -u "$cyber") || exit 1
missing=
for name in memset memcpy memmove memcmp; do
  printf '%s\n' "$imports" | grep -qx "_$name" || missing="$missing $name"
done
[ -z "$missing" ] && { echo "memset, memcpy, memmove and memcmp come from the system"; exit 0; }

echo "$cyber does not import these from the system:$missing"
echo "The code needs a function that only compiler_rt has. Calls of its f128 functions are below."
echo "A stripped build shows the callers as _main. Build with -Dstrip=false for the names."
otool -tV "$cyber" | awk '
  /^[^ \t0-9].*:$/ { fn = $0; next }
  /\t(bl?|callq?|jmp)\t/ && $NF ~ /^___[a-z]+tf[a-z0-9]*$/ && fn !~ /^(___|_[a-z0-9]+f128:)/ { print "  " fn " " $NF }' | sort -u | head -20
echo "Look for f128 in the latest changes. std.json.parseFromSlice with a struct type uses it, std.json.Value does not."
exit 1
