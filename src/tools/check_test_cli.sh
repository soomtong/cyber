#!/bin/sh
# Checks `cyber test` with the files of src/test/runner: the search for `*_test.cy`, the lines of the cases, the counts
# and the exit status. Times and the path of the repository are taken out of the output before it is compared.
# usage: check_test_cli.sh [cyber]   (default: zig-out/bin/cyber)
root=$(cd "$(dirname "$0")/../.." && pwd)
cd "$root" || exit 1
cyber=${1:-zig-out/bin/cyber}
R=src/test/runner
# On Windows (Git Bash) the trace has the path as `C:\dir\file.cy`: its `\` are taken as `/` and the root is
# also taken out as `pwd -W` gives it.
wroot=$(pwd -W 2>/dev/null || pwd)
[ -n "$wroot" ] || wroot=$root
clean() {
  sed -E -e '/^ +at /s#\\#/#g' -e "s#$root/##g" -e "s#$wroot/##g" -e 's/[0-9]+(\.[0-9]+)? (ns|µs|ms|s)\)/T)/g'
}
fail=0
check() {
  name=$1; want_rc=$2; want=$3; shift 3
  got=$("$cyber" test "$@" 2>/dev/null | clean)
  rc=$("$cyber" test "$@" >/dev/null 2>&1; echo $?)
  if [ "$got" != "$want" ] || [ "$rc" != "$want_rc" ]; then
    echo "$name: unexpected output (rc=$rc, expected $want_rc):"
    printf '%s\n' "$got"
    echo "expected:"
    printf '%s\n' "$want"
    fail=1
  fi
}

check search 0 "$R/found/a_test.cy
  ok    adds (T)
  skip  later
$R/found/sub/b_test.cy
  ok (the file has no \`test.run\`)

1 passed, 0 failed, 1 skipped in 2 files (T)" "$R/found"

check failed 1 "$R/fail.cy
  ok    adds (T)
  FAIL  bad eq (T)
        Expected \`3\`, found \`4\`.
        at $R/fail.cy:8:5 bad_eq
          t.eq(3, 2 + 2)

1 passed, 1 failed in 1 file (T)
Failed files:
  $R/fail.cy" "$R/fail.cy"

# With a filter, a file without a matching case prints nothing.
check filter 0 "$R/fail.cy
  ok    adds (T)

1 passed, 0 failed in 1 file (T)" -filter adds "$R/fail.cy"
check filter_skip 0 "$R/found/a_test.cy
  skip  later

0 passed, 0 failed, 1 skipped in 2 files (T)" -filter=later "$R/found"

check nomatch 0 "
0 passed, 0 failed in 1 file (T)
No case has \`zzz\` in its name." -filter=zzz "$R/fail.cy"

check none 1 "" "$R/found/sub/none"
check option 2 "" -bogus
exit $fail
