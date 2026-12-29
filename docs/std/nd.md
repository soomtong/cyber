# nd

Arrays of numbers in one or two dimensions, with arithmetic on whole arrays in native code. It is a small part of what
`numpy` is in Python. For a few numbers, or for a loop that decides something for each element, a `[]float` is enough.

```cy
use nd
use test

m := nd.matrix({{1, 2, 3}, {4, 5, 6}})
test.eq(6.0, m[1, 2])
test.eq('[10.0  40.0]', (m[.., 0] * 10).text())
test.eq('[2.5  3.5  4.5]', m.mean({axis: 0}).text())
```

## API

| Name | What it does |
| --- | --- |
| `vector(xs)`, `matrix(rows)` | An array with a copy of the numbers. Also `nd.Matrix{{1, 2}, {3, 4}}`. |
| `zeros`, `ones`, `full(..., v)` | A vector of `n` or a matrix of `rows, cols`, all the same number. |
| `range(0..n)`, `linspace(a, b, n)`, `identity(n)` | Numbers in a row, `n` steps from `a` to `b`, the identity matrix. |
| `m[r, c]`, `m[r, ..]`, `m[.., c]`, `m[a..b, c..d]`, `v[a..b]` | A number, or a view of a part. All can be assigned. |
| `row(r)`, `col(c)`, `t()`, `reshape(...)` | Views: a row, a column, the transpose, another shape. |
| `copy()`, `to_slice()` | An array with its own numbers, and a `[]float`. |
| `+ - * / **`, `-a`, `+= -= *= /=` | Element by element, with an array of the same shape or a number. |
| `sum()`, `mean()`, `sum({axis: 0})` | Of all numbers, of each column (0) or of each row (1). |
| `shape()`, `rows()`, `cols()`, `len()` | The size. `len` is the number of elements. |
| `fill(v)`, `assign(a)` | Write to every place. |

`nd.Vector` and `nd.Matrix` are the types to write in a signature. They are `Nd[float, 1]` and `Nd[float, 2]`.

`cyber doc --api nd` prints every signature.

## Gotchas

An index with a range is a view, and so is `b := a`. Writing to it changes the original, as in NumPy. Call `copy()`
to keep the original.

```cy
use nd
use test

m := nd.zeros(2, 2)
col := m[.., 1]
col += 5
test.eq(5.0, m[0, 1])

own := m[.., 1].copy()
own += 1
test.eq(5.0, m[0, 1])
```

A view keeps the whole array in memory. Copy a small part of a large array when the rest is no longer needed.

`*` multiplies element by element. It is not the product of matrices.

The number of dimensions is part of the type, so `m[1]` on a matrix is a compile error. Write `m[1, ..]` for a row.
Arrays of different shapes do not stretch to fit: `m + v` is a compile error, and two matrices of different shapes panic.

`reshape` panics for a view whose elements are not side by side, such as a column or a transpose. Call `copy()` first.

A mean of an empty array is NaN, and a NaN in the input gives a NaN sum.

```cy
use math
use nd
use test

test.eq(true, math.is_nan(nd.zeros(0).mean()))
test.eq(true, math.is_nan(nd.vector({1, math.nan}).sum()))
```

A loop such as `for 0..m.rows() |r|:` that reads `m[r, c]` is slower than one over a `[][]float`. Use whole-array
operations, or `to_slice()` before the loop.

## See also

[Number arrays](../docs.md#number-arrays) in the manual, [math](math.md), [random](random.md) and [csv](csv.md).
