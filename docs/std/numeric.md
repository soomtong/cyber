# numeric

Arrays of numbers in one or two dimensions, with arithmetic on whole arrays in native code. It is a small part of what
`numpy` is in Python. For a few numbers, or for a loop that decides something for each element, a `[]float` is enough.
The functions of [math](math.md) take one number, those of `numeric` take many at once.

```cy
use numeric
use test

m := numeric.matrix({{1, 2, 3}, {4, 5, 6}})
test.eq(6.0, m[1, 2])
test.eq('[10.0  40.0]', (m[.., 0] * 10).text())
test.eq('[2.5  3.5  4.5]', m.mean({axis: 0}).text())
```

## API

| Name | What it does |
| --- | --- |
| `vector(xs)`, `matrix(rows)` | An array with a copy of the numbers. Also `numeric.Matrix{{1, 2}, {3, 4}}`. |
| `zeros`, `ones`, `full(..., v)` | A vector of `n` or a matrix of `rows, cols`, all the same number. |
| `range(0..n)`, `linspace(a, b, n)`, `identity(n)` | Numbers in a row, `n` steps from `a` to `b`, the identity matrix. |
| `m[r, c]`, `m[r, ..]`, `m[.., c]`, `m[a..b, c..d]`, `v[a..b]` | A number, or a view of a part. All can be assigned. |
| `row(r)`, `col(c)`, `t()`, `reshape(...)` | Views: a row, a column, the transpose, another shape. |
| `v.take(idx)`, `m.take_rows(idx)`, `m.take_cols(idx)` | The numbers, rows or columns at a list of indexes, in that order. |
| `copy()`, `to_slice()` | An array with its own numbers, and a slice of them. |
| `vector(int, xs)`, `matrix(int, rows)`, `zeros(int, n)`, `a.to(int)` | Arrays of `int` or `f32` instead of `float`. |
| `+ - * / **`, `-a`, `+= -= *= /=` | Element by element, with an array of the same shape or a number. |
| `sum`, `mean`, `min`, `max`, `variance`, `std`, `median`, `quantile(p)` | Of all numbers, or with `{axis: 0}` of each column and `{axis: 1}` of each row. |
| `argmin`, `argmax`, `cumsum`, `sorted`, `argsort` | Of a vector. |
| `a > 1`, `a == b`, ... | A mask: a `bool` for each number. |
| `from_rows(rows, {cols, blank})` | A matrix from rows of text, such as those of `csv`. |
| `add_row(v)`, `sub_col(v)`, ... | `+ - * /` of each row or column with a vector: `add`, `sub`, `mul`, `div`. |
| `stack_rows(vs)`, `stack_cols(vs)` | A matrix of vectors. |
| `histogram(bins)` | The `counts` and `edges` of ranges of the same width. |
| `v.dot(w)`, `m.matmul(m2)`, `m.matmul(v)` | The product of vectors, matrices, or a matrix and a vector. |
| `any`, `all`, `count`, `both`, `either`, `negate` | Of a mask. |
| `v[mask]`, `v[mask] = 0`, `m.filter_rows(mask)`, `numeric.where(mask, a, b)` | Pick or change what a mask selects. |
| `is_nan`, `drop_nan`, `fill_nan(x)`, `{axis: 0, skip_nan: true}` | Missing numbers, which are NaN. |
| `sqrt`, `exp`, `ln`, `abs`, `round`, `floor`, `ceil`, `clip(lo, hi)`, `map(f)` | A function of each number. |
| `equal(b)`, `close_to(b, tolerance)` | One `bool` for two arrays. |
| `shape()`, `rows()`, `cols()`, `len()` | The size. `len` is the number of elements. |
| `fill(v)`, `assign(a)` | Write to every place. |

`numeric.Vector` and `numeric.Matrix` are the types to write in a signature. They are `NdArray[float, 1]` and
`NdArray[float, 2]`, where the second argument is the number of dimensions. `IntVector`, `IntMatrix`, `F32Vector` and `F32Matrix` are the ones
for `int` and `f32`.

`cyber doc --api numeric` prints every signature.

## Gotchas

An index with a range is a view, and so is `b := a`. Writing to it changes the original, as in NumPy. Call `copy()`
to keep the original.

```cy
use numeric
use test

m := numeric.zeros(2, 2)
col := m[.., 1]
col += 5
test.eq(5.0, m[0, 1])

own := m[.., 1].copy()
own += 1
test.eq(5.0, m[0, 1])
```

`take`, `take_rows` and a mask give new arrays, not views. Sort the rows of a table by a column with `argsort`:

```cy
use numeric
use test

table := numeric.matrix({{5200, 3}, {7900, 1}, {3100, 9}})
by_price := table.take_rows(table[.., 0].argsort())
test.eq('[3100.0  5200.0  7900.0]', by_price[.., 0].text())
test.eq('[9.0  3.0  1.0]', by_price[.., 1].text())
```

An array of `int` follows the rules of `int`: `/` drops the fraction, and an overflow or a division by zero panics. Arrays
of two types do not mix. Convert one with `to`. `matmul`, `dot`, `histogram`, `stack_rows`, `stack_cols`, `sqrt`, `exp`,
`ln`, `round`, `floor`, `ceil` and `close_to` are for `float` only.

```cy
use numeric
use test

counts := numeric.vector(int, {7, 2, 9})
test.eq('[3  1  4]', (counts / 2).text())
test.eq('[3.5  1.0  4.5]', (counts.to(float) / 2).text())
test.eq(6.0, counts.mean())
```

A view keeps the whole array in memory. Copy a small part of a large array when the rest is no longer needed.

`*` multiplies element by element. The product of matrices is `a.matmul(b)`.

`==` gives a mask, so `if a == b:` is a compile error, and so is all else that needs one `bool` from `==`: `test.eq(a, b)`,
`contains` of a list of arrays, `==` of a struct with an array in it. Use `a.equal(b)`, as in
`test.eq(true, a.equal(b))`. Join masks with `both` and `either`, since
`and` and `or` take one `bool` on each side.

```cy
use numeric
use test

v := numeric.vector({3, 1, 4, 1, 5})
test.eq('[3.0  4.0]', v[(v > 1).both(v < 5)].text())
test.eq(true, v.equal(v.copy()))
```

Shapes do not stretch as in NumPy: `m - v` of a matrix and a vector is a compile error, and `m.sub_row(v)` or
`m.sub_col(v)` says which way the vector goes.

`std` and `variance` divide by `n - 1`, as pandas and R do. NumPy divides by `n`: pass `{ddof: 0}` for that. A
matrix takes it with an axis, `m.std({axis: 0, ddof: 0})`. For all numbers of a matrix, make it a vector first:
`m.copy().reshape(m.len()).std({ddof: 0})`.

The number of dimensions is part of the type, so `m[1]` on a matrix is a compile error. Write `m[1, ..]` for a row.
Arrays of different shapes do not stretch to fit: `m + v` is a compile error, and two matrices of different shapes panic.

`reshape` panics for a view whose elements are not side by side, such as a column or a transpose. Call `copy()` first.

A mean of an empty array is NaN, and a NaN in the input gives a NaN sum.

```cy
use math
use numeric
use test

test.eq(true, math.is_nan(numeric.zeros(0).mean()))
test.eq(true, math.is_nan(numeric.vector({1, math.nan}).sum()))

m := numeric.matrix({{1, 10}, {math.nan, 20}})
test.eq('[1.0  15.0]', m.mean({axis: 0, skip_nan: true}).text())
test.eq(1.0, m[.., 0].drop_nan().mean())
```

A loop such as `for 0..m.rows() |r|:` that reads `m[r, c]` is slower than one over a `[][]float`. Use whole-array
operations, or `to_slice()` before the loop.

## See also

[Number arrays](../docs.md#number-arrays) in the manual, [math](math.md), [random](random.md) and [csv](csv.md).
