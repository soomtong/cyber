# test

Assertions that panic when they fail. Use it to check a script's own rules in a second script, run with
`cyber domain_test.cy`. There is no test runner: for a failure that a user should see, return an error instead.

```cy
use test

test.eq(4, 2 + 2)
test.assert('cyber'.contains('cy'))
test.eq_near(0.3, 0.1 + 0.2)
test.eq([]int{1, 2}, []int{1, 2})
```

## API

| Name | What it does |
| --- | --- |
| `assert(pred)` | Panics if `pred` is `false`. It takes no message. |
| `eq(exp, act)` | Panics if the two values are not equal. Both have the same type. |
| `eq_near(exp, act)`, `eq_near(exp, act, eps)` | Compares floats within `eps`, 1e-5 by default. |
| `eq_span(exp, act)` | Compares two spans and reports the first element that differs. |
| `eq_type(exp, act)` | Compares two types at compile time. |
| `fail()`, `fail(msg)` | Panics with 'AssertError'. |

`cyber doc --api test` prints every signature.

## Gotchas

The first failed assertion ends the program with exit status 1. The assertions after it do not run, and no count of
passed tests is printed.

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
