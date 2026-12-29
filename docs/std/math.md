# math

Constants, the functions of C's `math.h` for `float`, and tests for infinity and NaN. `abs`, `min` and `max` also
work on integers. For random numbers use [random](random.md).

```cy
use math
use test

test.eq(5.0, math.hypot(3, 4))
test.eq(45.0, math.rad_to_deg(math.atan2(1, 1)))
test.eq(3, math.abs(-3))
test.eq(4, int(math.ceil(3.2)))
```

## API

| Name | What it does |
| --- | --- |
| `pi`, `e`, `inf`, `neginf`, `nan` | Constants. |
| `abs(x)`, `min(a, b)`, `max(a, b)` | For `float` and integers. The result has the type of the arguments. |
| `floor`, `ceil`, `round`, `trunc` | Round a `float`. The result is a `float`; `int(x)` converts it. |
| `sqrt`, `cbrt`, `pow`, `hypot`, `exp` | Powers and roots. |
| `ln(x)`, `log2(x)`, `log10(x)`, `log(base, x)` | Logarithms. |
| `sin`, `cos`, `tan`, `asin`, `acos`, `atan`, `atan2(y, x)` | Trigonometry in radians. |
| `deg_to_rad(d)`, `rad_to_deg(r)` | Angle conversions. |
| `is_nan(x)`, `is_inf(x)`, `is_finite(x)`, `is_int(x)` | Tests of a `float`. |

`cyber doc --api math` prints every signature. The manual section is [Math](../docs.md#math).

## Gotchas

A result that does not exist is not an error. `math.sqrt(-1.0)` is `nan`, and `nan` is not equal to anything, so test
with `is_nan`. `float.parse` accepts `'nan'` and `'inf'`, so check numbers from input with `is_finite`.

```cy
use math
use test

x := math.sqrt(-1.0)
test.assert(x != x)
test.assert(math.is_nan(x))
test.assert(!math.is_finite(float.parse('inf')!))
```

`int(x)` panics with 'The float is NaN or out of the range of `int`.' for such a value. Check before you convert.

`round` takes a half away from zero, not to the even number as Python's `round` does. It has no digit count: format
with `x.fmt({places: 2})` to print two decimals. `trunc` rounds toward zero and `floor` rounds down.

```cy
use math
use test

test.eq(3.0, math.round(2.5))
test.eq(-3.0, math.round(-2.5))
test.eq(-2.0, math.floor(-1.5))
test.eq(-1.0, math.trunc(-1.5))
test.eq('37.13', str(37.129.fmt({places: 2})))
```

`/` and `%` on integers are part of the language, not of `math`, and they differ from Python: the quotient rounds
toward zero and the remainder has the sign of the left side.

```cy
use test

test.eq(-3, -7 / 2)
test.eq(-1, -7 % 2)
```

`log` takes the base first: `math.log(2.0, 8.0)` is `3.0`. Python's `math.log(x, base)` has the other order, and its
`math.log(x)` is `math.ln(x)` here.

```cy
use math
use test

test.eq(3.0, math.log(2.0, 8.0))
```

`min` and `max` take two values of one type: `math.max(a, b)` with an `int` and a
`float` variable is a compile error. With a `nan`
argument the result depends on the order.

```cy
use math
use test

test.eq(1.0, math.max(1.0, math.nan))
test.assert(math.is_nan(math.max(math.nan, 1.0)))
```

`math.abs(int.min)` panics with 'Integer overflow.'.

`math.random()` does not exist. Write `random.float()`.

## Real programs

- [examples/distance.cy](../../examples/distance.cy): haversine distance and compass bearing.
- [examples/closest_pair.cy](../../examples/closest_pair.cy): `hypot`, `inf` as a start value and checked input.
- [examples/col_stats.cy](../../examples/col_stats.cy): standard deviation, quartiles and histograms with `nan`.
- [examples/mortgage.cy](../../examples/mortgage.cy): rounding money to integer cents.
- [examples/limit.cy](../../examples/limit.cy): most of the functions, behind a small expression evaluator.

From [examples/distance.cy](../../examples/distance.cy):
```cy
fn central_angle(a Place, b Place) -> float:
    lat1, lat2 := math.deg_to_rad(a.lat), math.deg_to_rad(b.lat)
    dlat := lat2 - lat1
    dlon := math.deg_to_rad(b.lon - a.lon)
    h := math.sin(dlat / 2) ** 2 + math.cos(lat1) * math.cos(lat2) * math.sin(dlon / 2) ** 2
    return 2 * math.asin(math.sqrt(math.min(1.0, h)))
```

Input that is not a finite number is rejected:

From [examples/closest_pair.cy](../../examples/closest_pair.cy):
```cy
        x := float.parse(parts[0].trim()) !else math.nan
        y := float.parse(parts[1].trim()) !else math.nan
        -- `float.parse` takes `inf` and `nan` too.
        if math.is_finite(x) and math.is_finite(y) and math.abs(x) <= MaxCoord and math.abs(y) <= MaxCoord:
            return Point{x: x, y: y}
```

## See also

[random](random.md), and [test](test.md) for `eq_near` to compare floats.
