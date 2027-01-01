# test

Assertions that panic when they fail, and a runner of named cases. Use it to check a script's own rules in a second
script, `domain_test.cy`, that `cyber test` finds and runs. For a failure that a user should see, return an error
instead.

```cy
use test

test.eq(4, 2 + 2)
test.assert('cyber'.contains('cy'))
test.eq_near(0.3, 0.1 + 0.2)
test.eq([]int{1, 2}, []int{1, 2})
```

A test file gives its cases to `run`:

```cy
use test

fn adds() -> !void:
    test.eq(4, 2 + 2)

fn parses() -> !void:
    test.eq(42, int.parse('42')!)

test.run({
    test.it('adds', adds),
    test.it('parses', parses),
})
```

```text
ok    adds (1.02 ms)
ok    parses (0.98 ms)

2 passed, 0 failed (2.31 ms)
```

A failed case prints its message and the line of the test file where it failed:

```text
FAIL  parses (1.10 ms)
      Expected `42`, found `41`.
      at /work/parse_test.cy:7:5 parses
        test.eq(42, int.parse('41')!)
```

`cyber test` runs every `*_test.cy` file below the current directory, each in a process of its own:

```bash
cyber test
cyber test src -filter parse
cyber test -bench
```

## API

| Name | What it does |
| --- | --- |
| `assert(pred)` | Panics if `pred` is `false`. It takes no message. |
| `eq(exp, act)` | Panics if the two values are not equal. Both have the same type. Values of more than one line show the lines that differ. |
| `eq_near(exp, act)`, `eq_near(exp, act, eps)` | Compares floats within `eps`, 1e-5 by default. |
| `eq_span(exp, act)` | Compares two spans and reports the first element that differs. |
| `eq_type(exp, act)` | Compares two types at compile time. |
| `fail()`, `fail(msg)` | Panics with 'AssertError'. |
| `it(name, fn)` | A case of `run`. It fails when it panics or returns an error. |
| `skip(name, fn)` | A case that `run` leaves out and counts. |
| `only(name, fn)` | A case that runs with the other `only` cases while the rest are left out. The run then fails. |
| `on_main(name, fn)` | A case that runs on the main thread, for code that uses a `global` of heap values. |
| `bench(name, fn)` | A benchmark: the median time of one call. Runs only with `cyber test -bench`. |
| `run(cases)` | Runs the cases, prints a line for each and the counts, and panics at the end if a case failed. |

`cyber doc --api test` prints every signature.

## Gotchas

Outside `run`, the first failed assertion ends the program with exit status 1, and the assertions after it do not run.
Inside `run` it ends only its case.

`run` runs each case on a thread of its own, so a case cannot read a `global` that holds heap values, such as a list
or a text: the case fails with 'A spawned thread cannot use the global ...'. Make it `on_main`, where a panic ends the
run, or pass the value in a closure, which gets a copy. On WASI, which has no threads, every case runs on the main
thread.

`test.case` cannot be written: `case` is a keyword. The function is `it`, as in Jest and Bun.

`cyber test -filter text` runs the cases whose name contains `text`. A file run on its own reads the filter from the
variable `CYTEST_FILTER`, and `CYTEST_BENCH=1` runs the benchmarks.

`cyber test` gives each file an empty standard input, and waits for a file as long as it runs: there is no time
limit. A case that never returns stops the run.

A `test.run` inside a case reports like a file run on its own, and a failure there fails the outer case. A file can
call `run` more than once, and `cyber test` adds up the counts, but the first `run` with a failure ends the file.
`bench` cases run with `-bench` even when the run has `only` cases.

A benchmark calls the function in batches that grow until one takes about 10 ms, then for about a second, at most 100 batches,
and prints the median time of a
call with the spread of the batches. The function runs on the main thread, and its result is not kept, so a call whose
result is never used still runs: the compiler does not remove it.

The expected value comes first: `eq(exp, act)`. The message is 'Expected `3`, found `4`.', so swapped arguments give
a misleading report.

Both arguments of `eq` need one type. `test.eq(1, 1.0)` and a comparison of an `int` with a `?int` are compile errors.
Unwrap an option with `.?`, which panics on `none`.

```cy
use test

var found ?int = 3
var missing ?int = none
test.eq(3, found.?)
test.assert(missing == none)
```

`eq` on floats is exact: `test.eq(0.3, 0.1 + 0.2)` fails. Use `eq_near`, whose `eps` is an absolute difference, not a
relative one.

`eq_near` fails when a value is `nan`, even for two `nan`s, as Python's `math.isclose` does. An infinity is near
the same infinity only. Check that a result is `nan` with `math.is_nan`.

```cy
use math
use test

test.eq_near(math.inf, math.inf)
test.assert(math.is_nan(0.0 / 0.0))
```

To check that a call fails, compare `unwrap_error()`. It panics when the call succeeds. A panic cannot be caught, so
a call that is meant to panic cannot be tested in the same program.

```cy
use test
use time

res := time.parse_date('2026-02-30')
test.eq(error.Range, res.unwrap_error())
```

## Real programs

The domain versions of the examples keep their rules free of input and output, and test them with `test`.

- [examples/money/domain_test.cy](../../examples/money/domain_test.cy): money rules and refused operations.
- [examples/records/domain_test.cy](../../examples/records/domain_test.cy): due dates and fines.
- [examples/network/domain_test.cy](../../examples/network/domain_test.cy): parsing rules without a network.
- [examples/files/domain_test.cy](../../examples/files/domain_test.cy): file rules without a disk.

A helper that also reports a success that should have failed:

From [examples/money/domain_test.cy](../../examples/money/domain_test.cy):
```cy
-- The result `res` must be the error `exp`.
fn eq_err(exp error, res %E!%T):
    _ = res !else |err|:
        var got error = err
        test.eq(exp, got)
        return
    test.fail('expected %{exp}, found a value')
```

## See also

[math](math.md) for the tests of floats, and [time](time.md) for dates in tests.
