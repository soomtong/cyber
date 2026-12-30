use math
use meta

--| Arrays of numbers in one or two dimensions, of `float` or else of `int` or `f32`. A whole array is added, scaled or
--| summed at once in native code, which is many times faster than a loop over a `[]float`. `math` is for one number,
--| `numeric` for many at once.
--| - `Vector` has one dimension and `Matrix` has rows and columns.
--| - An index with a range gives a view: it shares the numbers, so writing to it changes the original.
--|
--| ```cy
--| use numeric
--|
--| m := numeric.matrix({{1, 2, 3}, {4, 5, 6}})
--| print(m[1, 2])                     --> 6.0
--| print(m[.., 0] * 10)               --> [10.0  40.0]
--| print(m.mean({axis: 0}))           --> [2.5  3.5  4.5]
--| ```
--| Similar modules are Python's `numpy`, Rust's `ndarray` and Nim's `Arraymancer`.

--| An array of `N` dimensions, 1 or 2, of the elements `T`: `float`, `f32`, `int`, or `bool` for a mask. Make one with
--| `vector`, `matrix`, `zeros` and the like. `b := a` shares the numbers, as with a slice, and `a.copy()` has its own.
--| Arithmetic follows the rules of one number of the type: with `int`, `/` drops the fraction, and an overflow or a
--| division by zero panics. Arrays of two types do not mix: `a.to(float)` converts.
type NdArray[T Any, const N int]:
    with Display
    -data []T

    -- The index in `data` of the first element.
    -offset int
    -dims [N]int

    -- The distance in `data` between neighbors in each dimension.
    -steps [N]int

--| An array of one dimension.
type Vector = NdArray[float, 1]

--| An array of rows and columns.
type Matrix = NdArray[float, 2]

--| Whole numbers, such as counts, exact up to `int.max`. Make one with `numeric.vector(int, xs)` or `v.to(int)`.
type IntVector = NdArray[int, 1]

type IntMatrix = NdArray[int, 2]

--| Numbers with about 7 digits in half the memory of `float`.
type F32Vector = NdArray[f32, 1]

type F32Matrix = NdArray[f32, 2]

--| The answers of a comparison, such as `v > 1`: a `bool` for each number of a vector.
type Mask = NdArray[bool, 1]

--| The dimension that a `sum`, a `median` and the like take away.
type AxisOptions:
    --| 0 goes down the rows and gives a number for each column. 1 goes along the columns and gives one for each row.
    axis int

    --| Leaves out the numbers that are NaN. A line without any number gives NaN, or 0 for `sum`.
    skip_nan bool = false

--| How `variance` and `std` take a dimension away.
type SpreadOptions:
    --| As in `AxisOptions`.
    axis int

    --| What is subtracted from the count of numbers. 1 is for a sample, 0 for all of the population.
    ddof int = 1

    --| As in `AxisOptions`.
    skip_nan bool = false

--| How `variance` and `std` treat a vector.
type DdofOptions:
    --| As in `SpreadOptions`.
    ddof int = 1

--| The errors of `from_rows`. `Diag` tells where and why.
type Error error:
    --| A cell is not a number.
    case Type
    --| A row has too few cells, or without `cols` another number of cells than the first row.
    case FieldCount

--| Where and why `from_rows` failed.
type Diag:
    msg str = ''
    --| The index of the row in the argument, from 0.
    row int = 0
    --| The index of the cell in the row, from 0.
    col int = 0

--| How `from_rows` reads a table.
type RowOptions:
    --| The indexes of the columns to read, in the order of the result. Without it all columns are read.
    cols ?[]int = none
    --| The number that an empty cell gives, such as `math.nan`. Without it an empty cell is `error.Type`.
    blank ?float = none

--| What `histogram` gives.
type Histogram:
    --| How many numbers each bin has.
    counts []int
    --| The limits of the bins, one more than there are bins. Bin `i` has the numbers from `edges[i]` up to, but not
    --| including, `edges[i + 1]`. The last bin has its upper limit too.
    edges Vector

-- The operations of the kernels, in the order of `Op` in `numeric.zig`. `Second` gives the right operand, for copies.
const Add = 0
const Sub = 1
const Mul = 2
const Div = 3
const Pow = 4
const Second = 5

-- In the order of `Reduce`, `Cmp`, `Logic` and `Unary` in `numeric.zig`.
const ReduceSum = 0
const ReduceMean = 1
const ReduceVar = 2
const ReduceMin = 3
const ReduceMax = 4

const Lt = 0
const Le = 1
const Gt = 2
const Ge = 3
const Eq = 4
const Ne = 5

const Both = 0
const Either = 1
const Same = 2
const Differ = 3
const SecondMask = 4

const Sqrt = 0
const Exp = 1
const Ln = 2
const Abs = 3
const Round = 4
const Floor = 5
const Ceil = 6

-- The blocks of `matmul_`, as in `numeric.zig`.
const TileRows = 4
const TileCols = 8
const BlockInner = 256
const BlockRows = 96
const BlockCols = 512

-- An array comes as its buffer, its offset, and the steps between rows and between columns.
#[bind] -fn binary_(op int, rows int, cols int, a [&]float, ao int, ar int, ac int, b [&]float, bo int, br int,
    bc int, out [&]float, oo int, or_ int, oc int)
#[bind='binary_f32_'] -fn binary_(op int, rows int, cols int, a [&]f32, ao int, ar int, ac int, b [&]f32, bo int,
    br int,
    bc int, out [&]f32, oo int, or_ int, oc int)
#[bind='binary_int_'] -fn binary_(op int, rows int, cols int, a [&]int, ao int, ar int, ac int, b [&]int, bo int,
    br int,
    bc int, out [&]int, oo int, or_ int, oc int)
#[bind] -fn scalar_(op int, rows int, cols int, a [&]float, ao int, ar int, ac int, k float, left bool, out [&]float,
    oo int, or_ int, oc int)
#[bind='scalar_f32_'] -fn scalar_(op int, rows int, cols int, a [&]f32, ao int, ar int, ac int, k f32, left bool,
    out [&]f32,
    oo int, or_ int, oc int)
#[bind='scalar_int_'] -fn scalar_(op int, rows int, cols int, a [&]int, ao int, ar int, ac int, k int, left bool,
    out [&]int,
    oo int, or_ int, oc int)
#[bind] -fn ramp_(out [&]float, start float, step float)
#[bind] -fn overlaps_(rows int, cols int, a [&]float, ao int, ar int, ac int, out [&]float, oo int, or_ int,
    oc int) -> bool
#[bind='overlaps_f32_'] -fn overlaps_(rows int, cols int, a [&]f32, ao int, ar int, ac int, out [&]f32, oo int, or_ int,
    oc int) -> bool
#[bind='overlaps_int_'] -fn overlaps_(rows int, cols int, a [&]int, ao int, ar int, ac int, out [&]int, oo int, or_ int,
    oc int) -> bool
#[bind] -fn sum_(rows int, cols int, a [&]float, ao int, ar int, ac int) -> float
#[bind] -fn text_(rows int, cols int, a [&]float, ao int, ar int, ac int) -> str
#[bind='text_f32_'] -fn text_(rows int, cols int, a [&]f32, ao int, ar int, ac int) -> str
#[bind='text_int_'] -fn text_(rows int, cols int, a [&]int, ao int, ar int, ac int) -> str
#[bind] -fn text_mask_(rows int, cols int, a [&]bool, ao int, ar int, ac int) -> str
#[bind] -fn reduce_axis_(op int, axis int, ddof int, skip_nan bool, rows int, cols int, a [&]float, ao int, ar int,
    ac int, out [&]float)
#[bind] -fn variance_(ddof int, rows int, cols int, a [&]float, ao int, ar int, ac int) -> float
#[bind] -fn extreme_(greatest bool, rows int, cols int, a [&]float, ao int, ar int, ac int) -> float
#[bind] -fn arg_extreme_(greatest bool, n int, a [&]float, ao int, ar int, ac int) -> int
#[bind] -fn cumsum_(n int, a [&]float, ao int, ar int, ac int, out [&]float)
#[bind] -fn dot_(rows int, cols int, a [&]float, ao int, ar int, ac int, b [&]float, bo int, br int, bc int,
    out [&]float)
#[bind] -fn matmul_(rows int, inner int, cols int, a [&]float, ao int, ar int, ac int, b [&]float, bo int, br int,
    bc int, tmp [&]float, out [&]float) -> bool
#[bind] -fn histogram_(xs [&]float, edges [&]float, counts [&]int)
#[bind] -fn sort_(xs [&]float)
#[bind='sort_int_'] -fn sort_(xs [&]int)
#[bind] -fn argsort_(xs [&]float, out [&]int)
#[bind='argsort_int_'] -fn argsort_(xs [&]int, out [&]int)
#[bind] -fn quantile_(p float, axis int, skip_nan bool, rows int, cols int, a [&]float, ao int, ar int, ac int,
    tmp [&]float, out [&]float)
#[bind] -fn compare_(op int, rows int, cols int, a [&]float, ao int, ar int, ac int, b [&]float, bo int, br int,
    bc int, out [&]bool, oo int, or_ int, oc int)
#[bind='compare_f32_'] -fn compare_(op int, rows int, cols int, a [&]f32, ao int, ar int, ac int, b [&]f32, bo int,
    br int,
    bc int, out [&]bool, oo int, or_ int, oc int)
#[bind='compare_int_'] -fn compare_(op int, rows int, cols int, a [&]int, ao int, ar int, ac int, b [&]int, bo int,
    br int,
    bc int, out [&]bool, oo int, or_ int, oc int)
#[bind] -fn compare_scalar_(op int, rows int, cols int, a [&]float, ao int, ar int, ac int, k float, out [&]bool,
    oo int, or_ int, oc int)
#[bind='compare_scalar_f32_'] -fn compare_scalar_(op int, rows int, cols int, a [&]f32, ao int, ar int, ac int, k f32,
    out [&]bool,
    oo int, or_ int, oc int)
#[bind='compare_scalar_int_'] -fn compare_scalar_(op int, rows int, cols int, a [&]int, ao int, ar int, ac int, k int,
    out [&]bool,
    oo int, or_ int, oc int)
#[bind] -fn logic_(op int, rows int, cols int, a [&]bool, ao int, ar int, ac int, b [&]bool, bo int, br int, bc int,
    out [&]bool, oo int, or_ int, oc int)
#[bind] -fn count_(rows int, cols int, a [&]bool, ao int, ar int, ac int) -> int
#[bind] -fn select_(rows int, cols int, m [&]bool, mo int, mr int, mc int, a [&]float, ao int, ar int, ac int,
    out [&]float)
#[bind='select_f32_'] -fn select_(rows int, cols int, m [&]bool, mo int, mr int, mc int, a [&]f32, ao int, ar int,
    ac int,
    out [&]f32)
#[bind='select_int_'] -fn select_(rows int, cols int, m [&]bool, mo int, mr int, mc int, a [&]int, ao int, ar int,
    ac int,
    out [&]int)
#[bind] -fn where_(rows int, cols int, m [&]bool, mo int, mr int, mc int, a [&]float, ao int, ar int, ac int,
    b [&]float, bo int, br int, bc int, out [&]float, oo int, or_ int, oc int)
#[bind='where_f32_'] -fn where_(rows int, cols int, m [&]bool, mo int, mr int, mc int, a [&]f32, ao int, ar int, ac int,
    b [&]f32, bo int, br int, bc int, out [&]f32, oo int, or_ int, oc int)
#[bind='where_int_'] -fn where_(rows int, cols int, m [&]bool, mo int, mr int, mc int, a [&]int, ao int, ar int, ac int,
    b [&]int, bo int, br int, bc int, out [&]int, oo int, or_ int, oc int)
#[bind] -fn unary_(op int, rows int, cols int, a [&]float, ao int, ar int, ac int, out [&]float, oo int, or_ int,
    oc int)
#[bind] -fn take_(rows int, cols int, a [&]float, ao int, ar int, ac int, idx [&]int, out [&]float) -> int
#[bind='take_f32_'] -fn take_(rows int, cols int, a [&]f32, ao int, ar int, ac int, idx [&]int, out [&]f32) -> int
#[bind='take_int_'] -fn take_(rows int, cols int, a [&]int, ao int, ar int, ac int, idx [&]int, out [&]int) -> int
#[bind] -fn reduce_int_(op int, axis int, rows int, cols int, a [&]int, ao int, ar int, ac int, out [&]int)
#[bind] -fn arg_extreme_int_(greatest bool, n int, a [&]int, ao int, ar int, ac int) -> int
#[bind] -fn cumsum_int_(n int, a [&]int, ao int, ar int, ac int, out [&]int)
#[bind='f32_to_float_'] -fn convert_(rows int, cols int, a [&]f32, ao int, ar int, ac int, out [&]float)
#[bind='int_to_float_'] -fn convert_(rows int, cols int, a [&]int, ao int, ar int, ac int, out [&]float)
#[bind='mask_to_float_'] -fn convert_(rows int, cols int, a [&]bool, ao int, ar int, ac int, out [&]float)
#[bind='float_to_f32_'] -fn convert_(rows int, cols int, a [&]float, ao int, ar int, ac int, out [&]f32)
#[bind='int_to_f32_'] -fn convert_(rows int, cols int, a [&]int, ao int, ar int, ac int, out [&]f32)
#[bind='mask_to_f32_'] -fn convert_(rows int, cols int, a [&]bool, ao int, ar int, ac int, out [&]f32)
#[bind='float_to_int_'] -fn convert_(rows int, cols int, a [&]float, ao int, ar int, ac int, out [&]int)
#[bind='f32_to_int_'] -fn convert_(rows int, cols int, a [&]f32, ao int, ar int, ac int, out [&]int)
#[bind='mask_to_int_'] -fn convert_(rows int, cols int, a [&]bool, ao int, ar int, ac int, out [&]int)

-- `n` zeros of the type of an element.
-fn blank(%T type, n int) -> []T:
    #if T == float or T == f32 or T == int:
        return []T(n, T(0))
    #else T == bool:
        return []T(n, false)
    #else:
        meta.error('An array of `numeric` holds `float`, `f32`, `int` or `bool`, not `' + type.name(T) + '`.')

-- Copies `xs` to `out` from the index `at`. Another type gets the error of `blank`.
-fn copy_to(out []%T, at int, xs [&]T):
    n := xs.len()
    #if T == bool:
        logic_(SecondMask, 1, n, xs, 0, 0, 1, xs, 0, 0, 1, out, at, 0, 1)
    #else T == float or T == f32 or T == int:
        binary_(Second, 1, n, xs, 0, 0, 1, xs, 0, 0, 1, out, at, 0, 1)

-- The number of elements of a shape.
-fn count(rows int, cols int) -> int:
    if rows < 0 or cols < 0:
        panic('The length of an array cannot be negative.')
    if cols != 0 and rows > int.max / cols:
        panic('An array of the shape [%{rows}, %{cols}] is too large.')
    return rows * cols

-fn wrap(data []%T) -> NdArray[T, 1]:
    return {data: data, offset: 0, dims: {data.len()}, steps: {1}}

-fn wrap(data []%T, rows int, cols int) -> NdArray[T, 2]:
    return {data: data, offset: 0, dims: {rows, cols}, steps: {cols, 1}}

--| Returns a vector with a copy of the numbers: `numeric.vector({1, 2.5, 4})`.
fn vector(xs [&]float) -> Vector:
    data := []float(xs.len(), 0.0)
    n := xs.len()
    binary_(Second, 1, n, xs, 0, 0, 1, xs, 0, 0, 1, data, 0, 0, 1)
    return wrap(data)

--| Returns a vector of another type than `float`: `numeric.vector(int, {1, 2, 4})`.
fn vector(%T type, xs [&]T) -> NdArray[T, 1]:
    data := blank(T, xs.len())
    copy_to(data, 0, xs)
    return wrap(data)

--| Returns a matrix with a copy of the rows: `numeric.matrix({{1, 2}, {3, 4}})`. Panics when the rows differ in length.
fn matrix(rows [&][]float) -> Matrix:
    return matrix(float, rows)

--| Returns a matrix of another type than `float`: `numeric.matrix(int, {{1, 2}, {3, 4}})`.
fn matrix(%T type, rows [&][]T) -> NdArray[T, 2]:
    cols := if (rows.len() == 0) 0 else rows[0].len()
    data := blank(T, count(rows.len(), cols))
    for 0..rows.len() |r|:
        xs := rows[r]
        if xs.len() != cols:
            panic('Row %{r} has %{xs.len()} numbers, row 0 has %{cols}.')
        copy_to(data, r * cols, xs)
    return wrap(data, rows.len(), cols)

--| Returns the numbers of a table of text, such as the rows of `csv.parse` after the header. A cell is read by
--| `float.parse`, with the spaces around it left out.
fn from_rows(rows [][]str, opts RowOptions) -> Error!Matrix:
    var diag Diag = {}
    return from_rows(rows, opts, &&diag)

fn from_rows(rows [][]str) -> Error!Matrix:
    var diag Diag = {}
    return from_rows(rows, {}, &&diag)

--| Returns the numbers of a table of text. On failure, `diag` tells where and why.
fn from_rows(rows [][]str, opts RowOptions, diag &&Diag) -> Error!Matrix:
    width := if (rows.len() == 0) 0 else rows[0].len()
    cols := opts.cols ?else all_cols(width)
    for cols |c|:
        if c < 0:
            panic('A column index cannot be negative: %{c}.')
    data := []float(count(rows.len(), cols.len()), 0.0)
    at := 0
    for rows |r, row|:
        if opts.cols == none and row.len() != width:
            diag.* = {msg: 'The row has %{row.len()} cells, the first row %{width}.', row: r, col: min(row.len(), width)}
            return error.FieldCount
        for cols |c|:
            if c >= row.len():
                diag.* = {msg: 'The row has %{row.len()} cells and none at the index %{c}.', row: r, col: c}
                return error.FieldCount
            cell := row[c].trim()
            if cell.len() == 0:
                data[at] = opts.blank ?else:
                    diag.* = {msg: 'The cell is empty.', row: r, col: c}
                    return error.Type
            else:
                data[at] = float.parse(cell) !else:
                    diag.* = {msg: '`%{cell}` is not a number.', row: r, col: c}
                    return error.Type
            at += 1
    return wrap(data, rows.len(), cols.len())

-- The first multiple of `m` from `n` up.
-fn round_up(n int, m int) -> int:
    return (n + m - 1) / m * m

-fn all_cols(n int) -> []int:
    res := []int(n, 0)
    for 0..n |i|:
        res[i] = i
    return res

--| Returns a matrix with the vectors as its rows. Panics when they differ in length.
fn stack_rows(vs []Vector) -> Matrix:
    cols := if (vs.len() == 0) 0 else vs[0].len()
    res := zeros(vs.len(), cols)
    for vs |i, v|:
        if v.len() != cols:
            panic('Vector %{i} has %{v.len()} numbers, vector 0 has %{cols}.')
        res.row(i).assign(v)
    return res

--| Returns a matrix with the vectors as its columns. Panics when they differ in length.
fn stack_cols(vs []Vector) -> Matrix:
    return stack_rows(vs).t().copy()

--| Returns a vector of `n` zeros.
fn zeros(n int) -> Vector:
    return full(n, 0.0)

--| Returns a matrix of zeros.
fn zeros(rows int, cols int) -> Matrix:
    return full(rows, cols, 0.0)

--| Returns a vector of zeros of another type: `numeric.zeros(int, 3)`.
fn zeros(%T type, n int) -> NdArray[T, 1]:
    return wrap(blank(T, count(1, n)))

--| Returns a matrix of zeros of another type.
fn zeros(%T type, rows int, cols int) -> NdArray[T, 2]:
    return wrap(blank(T, count(rows, cols)), rows, cols)

--| Returns a vector of `n` ones.
fn ones(n int) -> Vector:
    return full(n, 1.0)

--| Returns a matrix of ones.
fn ones(rows int, cols int) -> Matrix:
    return full(rows, cols, 1.0)

--| Returns a vector of ones of another type.
fn ones(%T type, n int) -> NdArray[T, 1]:
    res := wrap(blank(T, count(1, n)))
    res.fill(T(1))
    return res

--| Returns a matrix of ones of another type.
fn ones(%T type, rows int, cols int) -> NdArray[T, 2]:
    res := wrap(blank(T, count(rows, cols)), rows, cols)
    res.fill(T(1))
    return res

--| Returns a vector of `n` times the number `v`.
fn full(n int, v float) -> Vector:
    return wrap([]float(count(1, n), v))

--| Returns a matrix with the number `v` in every place.
fn full(rows int, cols int, v float) -> Matrix:
    return wrap([]float(count(rows, cols), v), rows, cols)

--| Returns a vector of `n` times `v` of another type: `numeric.full(int, 3, 7)`.
fn full(%T type, n int, v T) -> NdArray[T, 1]:
    res := wrap(blank(T, count(1, n)))
    res.fill(v)
    return res

--| Returns a matrix with `v` of another type in every place.
fn full(%T type, rows int, cols int, v T) -> NdArray[T, 2]:
    res := wrap(blank(T, count(rows, cols)), rows, cols)
    res.fill(v)
    return res

--| Returns the numbers of a range as a vector: `numeric.range(0..3)` is `[0.0  1.0  2.0]`. An empty range gives
--| an empty vector.
fn range(r Range) -> Vector:
    data := []float(max(r.end - r.start, 0), 0.0)
    ramp_(data, float(r.start), 1.0)
    return wrap(data)

--| Returns `n` numbers at even distances from `start` to `end`, both included. With `n` 1 it is only `start`.
fn linspace(start float, end float, n int) -> Vector:
    data := []float(count(1, n), 0.0)
    if n > 1:
        ramp_(data, start, (end - start) / float(n - 1))
        -- The rounding of the steps must not move the end.
        data[n - 1] = end
    else n == 1:
        data[0] = start
    return wrap(data)

--| Returns the matrix of `n` x `n` with ones on the diagonal and zeros elsewhere.
fn identity(n int) -> Matrix:
    m := zeros(n, n)
    for 0..n |i|:
        m.data[i * n + i] = 1.0
    return m

-- `Vector{1, 2}` and `var v numeric.Vector = {1, 2}`.
#[cond=N == 1]
fn NdArray[]::@init_sequence(xs [&]T) -> Self:
    return vector(T, xs)

#[cond=N == 2]
fn NdArray[]::@init_sequence(rows [&][]T) -> Self:
    return matrix(T, rows)

-- A vector is one row for the kernels.
-fn (&NdArray[]) n_rows() -> int:
    #if N == 1:
        return 1
    #else:
        return self.dims[0]

-fn (&NdArray[]) n_cols() -> int:
    return self.dims[N - 1]

-fn (&NdArray[]) row_step() -> int:
    #if N == 1:
        return 0
    #else:
        return self.steps[0]

-fn (&NdArray[]) col_step() -> int:
    return self.steps[N - 1]

--| The length of each dimension: `{rows, cols}` of a matrix.
fn (&NdArray[]) shape() -> [N]int:
    return self.dims

--| The number of elements. For a matrix it is the rows times the columns.
fn (&NdArray[]) len() -> int:
    return self.n_rows() * self.n_cols()

--| The number of rows.
#[cond=N == 2]
fn (&NdArray[]) rows() -> int:
    return self.dims[0]

--| The number of columns.
#[cond=N == 2]
fn (&NdArray[]) cols() -> int:
    return self.dims[1]

-fn (&NdArray[]) shape_text() -> str:
    #if N == 1:
        return '[%{self.dims[0]}]'
    #else:
        return '[%{self.dims[0]}, %{self.dims[1]}]'

-- The place in `data` of an element.
#[cond=N == 1]
-fn (&NdArray[]) at(i int) -> int:
    if i.ugt(self.dims[0] - 1) or self.dims[0] == 0:
        panic('The index %{i} is out of bounds for %{self.dims[0]} elements.')
    return self.offset + i * self.steps[0]

#[cond=N == 2]
-fn (&NdArray[]) at(r int, c int) -> int:
    if r.ugt(self.dims[0] - 1) or self.dims[0] == 0:
        panic('The row %{r} is out of bounds for the shape %{self.shape_text()}.')
    if c.ugt(self.dims[1] - 1) or self.dims[1] == 0:
        panic('The column %{c} is out of bounds for the shape %{self.shape_text()}.')
    return self.offset + r * self.steps[0] + c * self.steps[1]

--| The number at an index: `v[2]`.
#[cond=N == 1]
fn (&NdArray[]) @index(i int) -> T:
    return self.data[self.at(i)]

--| The number at a row and a column: `m[1, 2]`.
#[cond=N == 2]
fn (&NdArray[]) @index(r int, c int) -> T:
    return self.data[self.at(r, c)]

--| A view of a part of a vector: `v[1..3]`.
#[cond=N == 1]
fn (&NdArray[]) @slice(start int, end int) -> Self:
    w := (start..end).within(self.dims[0])
    return {data: self.data, offset: self.offset + w.start * self.steps[0], dims: {w.end - w.start}, steps: self.steps}

#[cond=N == 1]
fn (&NdArray[]) @slice(start int) -> Self:
    return self.@slice(start, self.dims[0])

#[cond=N == 1]
fn (&NdArray[]) @slice() -> Self:
    return self.*

--| A view of a part of a column: `m[.., 1]`, `m[0..2, 1]`.
#[cond=N == 2]
fn (&NdArray[]) @index(rs Range, c int) -> NdArray[T, 1]:
    w := rs.within(self.dims[0])
    col := self.col(c)
    return {data: self.data, offset: col.offset + w.start * self.steps[0], dims: {w.end - w.start},
        steps: {self.steps[0]}}

--| A view of a part of a row: `m[1, ..]`, `m[1, 0..2]`.
#[cond=N == 2]
fn (&NdArray[]) @index(r int, cs Range) -> NdArray[T, 1]:
    w := cs.within(self.dims[1])
    row := self.row(r)
    return {data: self.data, offset: row.offset + w.start * self.steps[1], dims: {w.end - w.start},
        steps: {self.steps[1]}}

--| A view of some rows and columns: `m[1..3, ..]`.
#[cond=N == 2]
fn (&NdArray[]) @index(rs Range, cs Range) -> Self:
    w := rs.within(self.dims[0])
    h := cs.within(self.dims[1])
    return {data: self.data, offset: self.offset + w.start * self.steps[0] + h.start * self.steps[1],
        dims: {w.end - w.start, h.end - h.start}, steps: self.steps}

--| A view of the row `r`, the same as `m[r, ..]`.
#[cond=N == 2]
fn (&NdArray[]) row(r int) -> NdArray[T, 1]:
    if r.ugt(self.dims[0] - 1) or self.dims[0] == 0:
        panic('The row %{r} is out of bounds for the shape %{self.shape_text()}.')
    return {data: self.data, offset: self.offset + r * self.steps[0], dims: {self.dims[1]}, steps: {self.steps[1]}}

--| A view of the column `c`, the same as `m[.., c]`.
#[cond=N == 2]
fn (&NdArray[]) col(c int) -> NdArray[T, 1]:
    if c.ugt(self.dims[1] - 1) or self.dims[1] == 0:
        panic('The column %{c} is out of bounds for the shape %{self.shape_text()}.')
    return {data: self.data, offset: self.offset + c * self.steps[1], dims: {self.dims[0]}, steps: {self.steps[0]}}

--| A view with the rows as columns.
#[cond=N == 2]
fn (&NdArray[]) t() -> Self:
    return {data: self.data, offset: self.offset, dims: {self.dims[1], self.dims[0]},
        steps: {self.steps[1], self.steps[0]}}

--| Writes a number: `v[2] = 1.5`.
#[cond=N == 1]
fn (&&NdArray[]) @set_index(i int, x T):
    self.data[self.at(i)] = x

--| Writes a number: `m[1, 2] = 1.5`.
#[cond=N == 2]
fn (&&NdArray[]) @set_index(r int, c int, x T):
    self.data[self.at(r, c)] = x

#[cond=N == 1]
-fn (&NdArray[]) within(r Range) -> Self:
    w := r.within(self.dims[0])
    return self.@slice(w.start, w.end)

--| Writes one number to a part of a vector: `v[0..2] = 0`.
#[cond=N == 1 and T != bool]
fn (&&NdArray[]) @set_index(r Range, x T):
    self.within(r).fill(x)

#[cond=N == 1 and (T == float or T == f32)]
fn (&&NdArray[]) @set_index(r Range, x int):
    self.within(r).fill(T(x))

#[cond=N == 1 and T == f32]
fn (&&NdArray[]) @set_index(r Range, x float):
    self.within(r).fill(T(x))

--| Writes the numbers of an array of the same shape to a part of a vector: `v[0..2] = a`.
#[cond=N == 1 and T != bool]
fn (&&NdArray[]) @set_index(r Range, a Self):
    self.within(r).assign(a)

--| Writes one number to a column: `m[.., 1] = 0`.
#[cond=N == 2 and T != bool]
fn (&&NdArray[]) @set_index(rs Range, c int, x T):
    self.@index(rs, c).fill(x)

#[cond=N == 2 and (T == float or T == f32)]
fn (&&NdArray[]) @set_index(rs Range, c int, x int):
    self.@index(rs, c).fill(T(x))

#[cond=N == 2 and T == f32]
fn (&&NdArray[]) @set_index(rs Range, c int, x float):
    self.@index(rs, c).fill(T(x))

--| Writes the numbers of an array of the same shape to a column: `m[.., 1] = a`.
#[cond=N == 2 and T != bool]
fn (&&NdArray[]) @set_index(rs Range, c int, a NdArray[T, 1]):
    self.@index(rs, c).assign(a)

--| Writes one number to a row: `m[1, ..] = 0`.
#[cond=N == 2 and T != bool]
fn (&&NdArray[]) @set_index(r int, cs Range, x T):
    self.@index(r, cs).fill(x)

#[cond=N == 2 and (T == float or T == f32)]
fn (&&NdArray[]) @set_index(r int, cs Range, x int):
    self.@index(r, cs).fill(T(x))

#[cond=N == 2 and T == f32]
fn (&&NdArray[]) @set_index(r int, cs Range, x float):
    self.@index(r, cs).fill(T(x))

--| Writes the numbers of an array of the same shape to a row: `m[1, ..] = a`.
#[cond=N == 2 and T != bool]
fn (&&NdArray[]) @set_index(r int, cs Range, a NdArray[T, 1]):
    self.@index(r, cs).assign(a)

--| Writes one number to a block: `m[0..2, 1..] = 0`.
#[cond=N == 2 and T != bool]
fn (&&NdArray[]) @set_index(rs Range, cs Range, x T):
    self.@index(rs, cs).fill(x)

#[cond=N == 2 and (T == float or T == f32)]
fn (&&NdArray[]) @set_index(rs Range, cs Range, x int):
    self.@index(rs, cs).fill(T(x))

#[cond=N == 2 and T == f32]
fn (&&NdArray[]) @set_index(rs Range, cs Range, x float):
    self.@index(rs, cs).fill(T(x))

--| Writes the numbers of an array of the same shape to a block: `m[0..2, 1..] = a`.
#[cond=N == 2 and T != bool]
fn (&&NdArray[]) @set_index(rs Range, cs Range, a Self):
    self.@index(rs, cs).assign(a)

--| Writes `x` to every place.
#[cond=T != bool]
fn (&NdArray[]) fill(x T):
    scalar_(Second, self.n_rows(), self.n_cols(), self.data, self.offset, self.row_step(), self.col_step(), x, false,
        self.data, self.offset, self.row_step(), self.col_step())

--| Writes the numbers of `o`, which has the same shape, to the places of this array. `m[.., 0] = v` does this for a
--| view.
#[cond=T != bool]
fn (&NdArray[]) assign(o Self):
    self.apply('assign', Second, &o, self.*)

--| Returns an array with its own numbers. Use it before writing to a view when the original must stay as it is, and to
--| keep a small part of a large array without its memory.
fn (&NdArray[]) copy() -> Self:
    res := self.like(T)
    #if T != bool:
        res.assign(self.*)
    #else:
        logic_(SecondMask, self.n_rows(), self.n_cols(), self.data, self.offset, self.row_step(), self.col_step(),
            self.data, self.offset, self.row_step(), self.col_step(), res.data, 0, res.row_step(), res.col_step())
    return res

--| Returns the numbers as a new slice, row by row.
fn (&NdArray[]) to_slice() -> []T:
    return self.copy().data

--| Returns an array with the elements in another type: `v.to(int)`, `counts.to(float)`. A `float` loses its fraction in
--| an `int`, as in `int(x)`, and panics when it does not fit. `f32` keeps about 7 digits. A mask gives 1 for `true` and 0
--| for `false`. The result has its own numbers.
fn (&NdArray[]) to(%U type) -> NdArray[U, N]:
    #if U == T:
        return self.copy()
    #else U == float or U == f32 or U == int:
        res := self.like(U)
        convert_(self.n_rows(), self.n_cols(), self.data, self.offset, self.row_step(), self.col_step(), res.data)
        return res
    #else:
        meta.error('`to` gives an array of `float`, `f32` or `int`, not of `' + type.name(U) + '`.')

--| Returns a new vector of the numbers at the indexes, in the order of `idx`: `v.take({3, 0, 3})`. With `argsort` it puts
--| numbers in the order of others: `fares.take(km.argsort())`. Panics for an index out of bounds.
#[cond=N == 1 and T != bool]
fn (&NdArray[]) take(idx [&]int) -> Self:
    out := blank(T, idx.len())
    bad := take_(self.dims[0], 1, self.data, self.offset, self.steps[0], 0, idx, out)
    if bad != -1:
        panic('The index %{idx[bad]} is out of bounds for %{self.dims[0]} elements.')
    return wrap(out)

--| Returns a new matrix of the rows at the indexes, in the order of `idx`: `m.take_rows(m[.., 0].argsort())` sorts the
--| rows by the first column. Panics for an index out of bounds.
#[cond=N == 2 and T != bool]
fn (&NdArray[]) take_rows(idx [&]int) -> Self:
    out := blank(T, count(idx.len(), self.dims[1]))
    bad := take_(self.dims[0], self.dims[1], self.data, self.offset, self.steps[0], self.steps[1], idx, out)
    if bad != -1:
        panic('The row %{idx[bad]} is out of bounds for the shape %{self.shape_text()}.')
    return wrap(out, idx.len(), self.dims[1])

--| Returns a new matrix of the columns at the indexes, in the order of `idx`. Panics for an index out of bounds.
#[cond=N == 2 and T != bool]
fn (&NdArray[]) take_cols(idx [&]int) -> Self:
    for idx |c|:
        if c < 0 or c >= self.dims[1]:
            panic('The column %{c} is out of bounds for the shape %{self.shape_text()}.')
    return self.t().take_rows(idx).t().copy()

-- Whether the elements lie side by side in `data`, row by row.
-fn (&NdArray[]) is_dense() -> bool:
    cols := self.n_cols()
    return (cols <= 1 or self.col_step() == 1) and (self.n_rows() <= 1 or self.row_step() == cols)

-fn (&NdArray[]) check_reshape(len int, to str):
    if len != self.len():
        panic('Cannot reshape %{self.len()} elements to %{to}.')
    if !self.is_dense():
        panic('Cannot reshape a view whose elements are not side by side. Call `copy()` first.')

--| Returns a view with the same numbers, row by row, as a vector of `n` elements. Panics when `n` is another number of
--| elements, and for a view that skips elements, such as a column: call `copy()` on it first.
fn (&NdArray[]) reshape(n int) -> NdArray[T, 1]:
    self.check_reshape(n, '[%{n}]')
    return {data: self.data, offset: self.offset, dims: {n}, steps: {1}}

--| Returns a view with the same numbers, row by row, as a matrix.
fn (&NdArray[]) reshape(rows int, cols int) -> NdArray[T, 2]:
    self.check_reshape(count(rows, cols), '[%{rows}, %{cols}]')
    return {data: self.data, offset: self.offset, dims: {rows, cols}, steps: {cols, 1}}

-- A new array of the same shape, with zeros or `false`.
-fn (&NdArray[]) like(%U type) -> NdArray[U, N]:
    data := blank(U, self.len())
    #if N == 1:
        return wrap(data)
    #else:
        return wrap(data, self.dims[0], self.dims[1])

-- A view that gives `k` in every place of the shape.
-fn (&NdArray[]) repeat(k %U) -> NdArray[U, N]:
    return {data: {k}, offset: 0, dims: self.dims, steps: [N]int(0)}

-fn (&NdArray[]) check_shape(verb str, o &NdArray[%U, N]):
    if self.n_rows() != o.n_rows() or self.n_cols() != o.n_cols():
        panic('Cannot %{verb} arrays of shapes %{self.shape_text()} and %{o.shape_text()}.')

-- Writes `self op o` to `out`.
#[cond=T != bool]
-fn (&NdArray[]) apply(verb str, op int, o &Self, out Self):
    self.check_shape(verb, o)
    -- An operand that shares memory with `out` in another order would change while it is read.
    if overlaps_(self.n_rows(), self.n_cols(), o.data, o.offset, o.row_step(), o.col_step(), out.data, out.offset,
        out.row_step(), out.col_step()):
        own := o.like(T)
        binary_(Second, self.n_rows(), self.n_cols(), o.data, o.offset, o.row_step(), o.col_step(), o.data, o.offset,
            o.row_step(), o.col_step(), own.data, 0, own.row_step(), own.col_step())
        self.apply(verb, op, &own, out)
        return
    binary_(op, self.n_rows(), self.n_cols(), self.data, self.offset, self.row_step(), self.col_step(), o.data, o.offset,
        o.row_step(), o.col_step(), out.data, out.offset, out.row_step(), out.col_step())

-- Writes `self op k`, or `k op self` with `left`, to `out`.
#[cond=T != bool]
-fn (&NdArray[]) scale(op int, k T, left bool, out Self):
    scalar_(op, self.n_rows(), self.n_cols(), self.data, self.offset, self.row_step(), self.col_step(), k, left,
        out.data, out.offset, out.row_step(), out.col_step())

#[cond=T != bool]
-fn (&NdArray[]) with_scalar(op int, k T, left bool) -> Self:
    res := self.like(T)
    self.scale(op, k, left, res)
    return res

#[cond=T != bool]
-fn (&NdArray[]) with_array(verb str, op int, o &Self) -> Self:
    res := self.like(T)
    self.apply(verb, op, o, res)
    return res

-- A matrix of this shape with `v` in every row, without copies of it.
#[cond=N == 2 and T != bool]
-fn (&NdArray[]) each_row(v &NdArray[T, 1]) -> Self:
    if v.dims[0] != self.dims[1]:
        panic('A vector of %{v.dims[0]} numbers does not fit the rows of the shape %{self.shape_text()}.')
    return {data: v.data, offset: v.offset, dims: self.dims, steps: {0, v.steps[0]}}

#[cond=N == 2 and T != bool]
-fn (&NdArray[]) each_col(v &NdArray[T, 1]) -> Self:
    if v.dims[0] != self.dims[0]:
        panic('A vector of %{v.dims[0]} numbers does not fit the columns of the shape %{self.shape_text()}.')
    return {data: v.data, offset: v.offset, dims: self.dims, steps: {v.steps[0], 0}}

--| `row + v` of each row, with a number of `v` for each column.
#[cond=N == 2 and T != bool]
fn (&NdArray[]) add_row(v NdArray[T, 1]) -> Self:
    return self.with_array('add', Add, &self.each_row(&v))

--| `col + v` of each column, with a number of `v` for each row.
#[cond=N == 2 and T != bool]
fn (&NdArray[]) add_col(v NdArray[T, 1]) -> Self:
    return self.with_array('add', Add, &self.each_col(&v))

--| `row - v` of each row, with a number of `v` for each column.
#[cond=N == 2 and T != bool]
fn (&NdArray[]) sub_row(v NdArray[T, 1]) -> Self:
    return self.with_array('subtract', Sub, &self.each_row(&v))

--| `col - v` of each column, with a number of `v` for each row.
#[cond=N == 2 and T != bool]
fn (&NdArray[]) sub_col(v NdArray[T, 1]) -> Self:
    return self.with_array('subtract', Sub, &self.each_col(&v))

--| `row * v` of each row, with a number of `v` for each column.
#[cond=N == 2 and T != bool]
fn (&NdArray[]) mul_row(v NdArray[T, 1]) -> Self:
    return self.with_array('multiply', Mul, &self.each_row(&v))

--| `col * v` of each column, with a number of `v` for each row.
#[cond=N == 2 and T != bool]
fn (&NdArray[]) mul_col(v NdArray[T, 1]) -> Self:
    return self.with_array('multiply', Mul, &self.each_col(&v))

--| `row / v` of each row, with a number of `v` for each column.
#[cond=N == 2 and T != bool]
fn (&NdArray[]) div_row(v NdArray[T, 1]) -> Self:
    return self.with_array('divide', Div, &self.each_row(&v))

--| `col / v` of each column, with a number of `v` for each row.
#[cond=N == 2 and T != bool]
fn (&NdArray[]) div_col(v NdArray[T, 1]) -> Self:
    return self.with_array('divide', Div, &self.each_col(&v))

--| The array with the sign of each number changed.
#[cond=T != bool]
fn (&NdArray[]) `-`() -> Self:
    return self.with_scalar(Mul, T(-1), false)

--| `a + b` of each pair of numbers. The shapes must be the same.
#[cond=T != bool]
fn (&NdArray[]) `+`(o &Self) -> Self:
    return self.with_array('add', Add, o)

--| `a + k` of each number.
#[cond=T != bool]
fn (&NdArray[]) `+`(k T) -> Self:
    return self.with_scalar(Add, k, false)

#[cond=T == float or T == f32]
fn (&NdArray[]) `+`(k int) -> Self:
    return self.with_scalar(Add, T(k), false)

#[cond=T == f32]
fn (&NdArray[]) `+`(k float) -> Self:
    return self.with_scalar(Add, T(k), false)

--| `k + a` of each number.
fn `+`(k float, a NdArray[float, %N]) -> NdArray[float, N]:
    return a.with_scalar(Add, k, true)

fn `+`(k int, a NdArray[float, %N]) -> NdArray[float, N]:
    return a.with_scalar(Add, float(k), true)

fn `+`(k f32, a NdArray[f32, %N]) -> NdArray[f32, N]:
    return a.with_scalar(Add, k, true)

fn `+`(k int, a NdArray[f32, %N]) -> NdArray[f32, N]:
    return a.with_scalar(Add, f32(k), true)

fn `+`(k float, a NdArray[f32, %N]) -> NdArray[f32, N]:
    return a.with_scalar(Add, f32(k), true)

fn `+`(k int, a NdArray[int, %N]) -> NdArray[int, N]:
    return a.with_scalar(Add, k, true)

--| `a += b` changes the numbers in place, also those of a view.
#[cond=T != bool]
fn (&&NdArray[]) `+=`(o Self):
    self.apply('add', Add, &o, self.*)

#[cond=T != bool]
fn (&&NdArray[]) `+=`(k T):
    self.scale(Add, k, false, self.*)

#[cond=T == float or T == f32]
fn (&&NdArray[]) `+=`(k int):
    self.scale(Add, T(k), false, self.*)

#[cond=T == f32]
fn (&&NdArray[]) `+=`(k float):
    self.scale(Add, T(k), false, self.*)

--| `a - b` of each pair of numbers. The shapes must be the same.
#[cond=T != bool]
fn (&NdArray[]) `-`(o &Self) -> Self:
    return self.with_array('subtract', Sub, o)

--| `a - k` of each number.
#[cond=T != bool]
fn (&NdArray[]) `-`(k T) -> Self:
    return self.with_scalar(Sub, k, false)

#[cond=T == float or T == f32]
fn (&NdArray[]) `-`(k int) -> Self:
    return self.with_scalar(Sub, T(k), false)

#[cond=T == f32]
fn (&NdArray[]) `-`(k float) -> Self:
    return self.with_scalar(Sub, T(k), false)

--| `k - a` of each number.
fn `-`(k float, a NdArray[float, %N]) -> NdArray[float, N]:
    return a.with_scalar(Sub, k, true)

fn `-`(k int, a NdArray[float, %N]) -> NdArray[float, N]:
    return a.with_scalar(Sub, float(k), true)

fn `-`(k f32, a NdArray[f32, %N]) -> NdArray[f32, N]:
    return a.with_scalar(Sub, k, true)

fn `-`(k int, a NdArray[f32, %N]) -> NdArray[f32, N]:
    return a.with_scalar(Sub, f32(k), true)

fn `-`(k float, a NdArray[f32, %N]) -> NdArray[f32, N]:
    return a.with_scalar(Sub, f32(k), true)

fn `-`(k int, a NdArray[int, %N]) -> NdArray[int, N]:
    return a.with_scalar(Sub, k, true)

--| `a -= b` changes the numbers in place, also those of a view.
#[cond=T != bool]
fn (&&NdArray[]) `-=`(o Self):
    self.apply('subtract', Sub, &o, self.*)

#[cond=T != bool]
fn (&&NdArray[]) `-=`(k T):
    self.scale(Sub, k, false, self.*)

#[cond=T == float or T == f32]
fn (&&NdArray[]) `-=`(k int):
    self.scale(Sub, T(k), false, self.*)

#[cond=T == f32]
fn (&&NdArray[]) `-=`(k float):
    self.scale(Sub, T(k), false, self.*)

--| `a * b` of each pair of numbers. The shapes must be the same.
#[cond=T != bool]
fn (&NdArray[]) `*`(o &Self) -> Self:
    return self.with_array('multiply', Mul, o)

--| `a * k` of each number.
#[cond=T != bool]
fn (&NdArray[]) `*`(k T) -> Self:
    return self.with_scalar(Mul, k, false)

#[cond=T == float or T == f32]
fn (&NdArray[]) `*`(k int) -> Self:
    return self.with_scalar(Mul, T(k), false)

#[cond=T == f32]
fn (&NdArray[]) `*`(k float) -> Self:
    return self.with_scalar(Mul, T(k), false)

--| `k * a` of each number.
fn `*`(k float, a NdArray[float, %N]) -> NdArray[float, N]:
    return a.with_scalar(Mul, k, true)

fn `*`(k int, a NdArray[float, %N]) -> NdArray[float, N]:
    return a.with_scalar(Mul, float(k), true)

fn `*`(k f32, a NdArray[f32, %N]) -> NdArray[f32, N]:
    return a.with_scalar(Mul, k, true)

fn `*`(k int, a NdArray[f32, %N]) -> NdArray[f32, N]:
    return a.with_scalar(Mul, f32(k), true)

fn `*`(k float, a NdArray[f32, %N]) -> NdArray[f32, N]:
    return a.with_scalar(Mul, f32(k), true)

fn `*`(k int, a NdArray[int, %N]) -> NdArray[int, N]:
    return a.with_scalar(Mul, k, true)

--| `a *= b` changes the numbers in place, also those of a view.
#[cond=T != bool]
fn (&&NdArray[]) `*=`(o Self):
    self.apply('multiply', Mul, &o, self.*)

#[cond=T != bool]
fn (&&NdArray[]) `*=`(k T):
    self.scale(Mul, k, false, self.*)

#[cond=T == float or T == f32]
fn (&&NdArray[]) `*=`(k int):
    self.scale(Mul, T(k), false, self.*)

#[cond=T == f32]
fn (&&NdArray[]) `*=`(k float):
    self.scale(Mul, T(k), false, self.*)

--| `a / b` of each pair of numbers. The shapes must be the same.
#[cond=T != bool]
fn (&NdArray[]) `/`(o &Self) -> Self:
    return self.with_array('divide', Div, o)

--| `a / k` of each number.
#[cond=T != bool]
fn (&NdArray[]) `/`(k T) -> Self:
    return self.with_scalar(Div, k, false)

#[cond=T == float or T == f32]
fn (&NdArray[]) `/`(k int) -> Self:
    return self.with_scalar(Div, T(k), false)

#[cond=T == f32]
fn (&NdArray[]) `/`(k float) -> Self:
    return self.with_scalar(Div, T(k), false)

--| `k / a` of each number.
fn `/`(k float, a NdArray[float, %N]) -> NdArray[float, N]:
    return a.with_scalar(Div, k, true)

fn `/`(k int, a NdArray[float, %N]) -> NdArray[float, N]:
    return a.with_scalar(Div, float(k), true)

fn `/`(k f32, a NdArray[f32, %N]) -> NdArray[f32, N]:
    return a.with_scalar(Div, k, true)

fn `/`(k int, a NdArray[f32, %N]) -> NdArray[f32, N]:
    return a.with_scalar(Div, f32(k), true)

fn `/`(k float, a NdArray[f32, %N]) -> NdArray[f32, N]:
    return a.with_scalar(Div, f32(k), true)

fn `/`(k int, a NdArray[int, %N]) -> NdArray[int, N]:
    return a.with_scalar(Div, k, true)

--| `a /= b` changes the numbers in place, also those of a view.
#[cond=T != bool]
fn (&&NdArray[]) `/=`(o Self):
    self.apply('divide', Div, &o, self.*)

#[cond=T != bool]
fn (&&NdArray[]) `/=`(k T):
    self.scale(Div, k, false, self.*)

#[cond=T == float or T == f32]
fn (&&NdArray[]) `/=`(k int):
    self.scale(Div, T(k), false, self.*)

#[cond=T == f32]
fn (&&NdArray[]) `/=`(k float):
    self.scale(Div, T(k), false, self.*)

--| `a ** b` of each pair of numbers. The shapes must be the same.
#[cond=T != bool]
fn (&NdArray[]) `**`(o &Self) -> Self:
    return self.with_array('raise', Pow, o)

--| `a ** k` of each number.
#[cond=T != bool]
fn (&NdArray[]) `**`(k T) -> Self:
    return self.with_scalar(Pow, k, false)

#[cond=T == float or T == f32]
fn (&NdArray[]) `**`(k int) -> Self:
    return self.with_scalar(Pow, T(k), false)

#[cond=T == f32]
fn (&NdArray[]) `**`(k float) -> Self:
    return self.with_scalar(Pow, T(k), false)

--| `k ** a` of each number.
fn `**`(k float, a NdArray[float, %N]) -> NdArray[float, N]:
    return a.with_scalar(Pow, k, true)

fn `**`(k int, a NdArray[float, %N]) -> NdArray[float, N]:
    return a.with_scalar(Pow, float(k), true)

fn `**`(k f32, a NdArray[f32, %N]) -> NdArray[f32, N]:
    return a.with_scalar(Pow, k, true)

fn `**`(k int, a NdArray[f32, %N]) -> NdArray[f32, N]:
    return a.with_scalar(Pow, f32(k), true)

fn `**`(k float, a NdArray[f32, %N]) -> NdArray[f32, N]:
    return a.with_scalar(Pow, f32(k), true)

fn `**`(k int, a NdArray[int, %N]) -> NdArray[int, N]:
    return a.with_scalar(Pow, k, true)

--| The sum of all numbers, 0 for an empty array.
#[cond=T == float]
fn (&NdArray[]) sum() -> float:
    return sum_(self.n_rows(), self.n_cols(), self.data, self.offset, self.row_step(), self.col_step())

#[cond=T == f32]
fn (&NdArray[]) sum() -> float:
    return self.to(float).sum()

--| The sum of whole numbers is exact. It panics when it does not fit in an `int`.
#[cond=T == int]
fn (&NdArray[]) sum() -> int:
    return self.reduce_all(ReduceSum)

-- One number for all elements.
#[cond=T == int]
-fn (&NdArray[]) reduce_all(op int) -> int:
    all := if (self.is_dense()) self.* else self.copy()
    res := []int{0}
    reduce_int_(op, 1, 1, self.len(), all.data, all.offset, 0, 1, res)
    return res[0]

#[cond=N == 2 and T == int]
-fn (&NdArray[]) reduce(op int, axis int) -> IntVector:
    check_axis(self.dims, axis, op == ReduceMin or op == ReduceMax)
    res := zeros(int, self.dims[1 - axis])
    reduce_int_(op, axis, self.dims[0], self.dims[1], self.data, self.offset, self.steps[0], self.steps[1], res.data)
    return res

-- Whole numbers have no NaN to leave out, so `skip_nan` changes nothing.
#[cond=N == 2 and T == int]
fn (&NdArray[]) sum(opts AxisOptions) -> IntVector:
    return self.reduce(ReduceSum, opts.axis)

#[cond=N == 2 and T == f32]
fn (&NdArray[]) sum(opts AxisOptions) -> Vector:
    return self.to(float).sum(opts)

#[cond=T == f32 or T == int]
fn (&NdArray[]) mean() -> float:
    return self.to(float).mean()

#[cond=N == 2 and (T == f32 or T == int)]
fn (&NdArray[]) mean(opts AxisOptions) -> Vector:
    return self.to(float).mean(opts)

#[cond=N == 2 and T == f32]
fn (&NdArray[]) min(opts AxisOptions) -> F32Vector:
    return self.to(float).min(opts).to(f32)

#[cond=N == 2 and T == f32]
fn (&NdArray[]) max(opts AxisOptions) -> F32Vector:
    return self.to(float).max(opts).to(f32)

#[cond=N == 2 and T == int]
fn (&NdArray[]) min(opts AxisOptions) -> IntVector:
    return self.reduce(ReduceMin, opts.axis)

#[cond=N == 2 and T == int]
fn (&NdArray[]) max(opts AxisOptions) -> IntVector:
    return self.reduce(ReduceMax, opts.axis)

-fn check_axis(dims [2]int, axis int, needs_one bool):
    if axis != 0 and axis != 1:
        panic('The axis of a matrix is 0 or 1, not %{axis}.')
    if needs_one and dims[axis] == 0 and dims[1 - axis] != 0:
        panic('An empty array has no least or greatest number.')

-- The numbers that `op` gives for each column or row.
#[cond=N == 2 and T == float]
-fn (&NdArray[]) reduce(op int, axis int, ddof int, skip_nan bool) -> Vector:
    check_axis(self.dims, axis, op == ReduceMin or op == ReduceMax)
    res := zeros(self.dims[1 - axis])
    reduce_axis_(op, axis, ddof, skip_nan, self.dims[0], self.dims[1], self.data, self.offset, self.steps[0],
        self.steps[1], res.data)
    return res

--| The sum of each column with `{axis: 0}`, or of each row with `{axis: 1}`.
#[cond=N == 2 and T == float]
fn (&NdArray[]) sum(opts AxisOptions) -> Vector:
    return self.reduce(ReduceSum, opts.axis, 0, opts.skip_nan)

--| The mean of all numbers, NaN for an empty array.
#[cond=T == float]
fn (&NdArray[]) mean() -> float:
    return self.sum() / float(self.len())

--| The mean of each column or row.
#[cond=N == 2 and T == float]
fn (&NdArray[]) mean(opts AxisOptions) -> Vector:
    return self.reduce(ReduceMean, opts.axis, 0, opts.skip_nan)

-- The statistics below are worked out in `float`.
#[cond=T == f32 or T == int]
fn (&NdArray[]) variance() -> float:
    return self.to(float).variance()

#[cond=N == 1 and (T == f32 or T == int)]
fn (&NdArray[]) variance(opts DdofOptions) -> float:
    return self.to(float).variance(opts)

#[cond=N == 2 and (T == f32 or T == int)]
fn (&NdArray[]) variance(opts SpreadOptions) -> Vector:
    return self.to(float).variance(opts)

#[cond=T == f32 or T == int]
fn (&NdArray[]) std() -> float:
    return self.to(float).std()

#[cond=N == 1 and (T == f32 or T == int)]
fn (&NdArray[]) std(opts DdofOptions) -> float:
    return self.to(float).std(opts)

#[cond=N == 2 and (T == f32 or T == int)]
fn (&NdArray[]) std(opts SpreadOptions) -> Vector:
    return self.to(float).std(opts)

#[cond=T == f32 or T == int]
fn (&NdArray[]) median() -> float:
    return self.to(float).median()

#[cond=N == 2 and (T == f32 or T == int)]
fn (&NdArray[]) median(opts AxisOptions) -> Vector:
    return self.to(float).median(opts)

#[cond=T == f32 or T == int]
fn (&NdArray[]) quantile(p float) -> float:
    return self.to(float).quantile(p)

#[cond=N == 2 and (T == f32 or T == int)]
fn (&NdArray[]) quantile(p float, opts AxisOptions) -> Vector:
    return self.to(float).quantile(p, opts)

--| The variance of all numbers as a sample: the sum of the squared distances from the mean, divided by `n - 1`. NaN
--| for fewer than two numbers.
#[cond=T == float]
fn (&NdArray[]) variance() -> float:
    return variance_(1, self.n_rows(), self.n_cols(), self.data, self.offset, self.row_step(), self.col_step())

--| The variance with another divisor: `v.variance({ddof: 0})` divides by `n`.
#[cond=N == 1 and T == float]
fn (&NdArray[]) variance(opts DdofOptions) -> float:
    return variance_(opts.ddof, 1, self.dims[0], self.data, self.offset, 0, self.steps[0])

--| The variance of each column or row.
#[cond=N == 2 and T == float]
fn (&NdArray[]) variance(opts SpreadOptions) -> Vector:
    return self.reduce(ReduceVar, opts.axis, opts.ddof, opts.skip_nan)

--| The standard deviation of all numbers as a sample, with `n - 1` below. NumPy divides by `n`: use `{ddof: 0}` for
--| that. A matrix takes `{ddof: 0}` only with an axis, so for all of its numbers write
--| `m.copy().reshape(m.len()).std({ddof: 0})`.
#[cond=T == float]
fn (&NdArray[]) std() -> float:
    return math.sqrt(self.variance())

#[cond=N == 1 and T == float]
fn (&NdArray[]) std(opts DdofOptions) -> float:
    return math.sqrt(self.variance(opts))

--| The standard deviation of each column or row.
#[cond=N == 2 and T == float]
fn (&NdArray[]) std(opts SpreadOptions) -> Vector:
    return self.variance(opts).sqrt()

--| The least number, NaN when one of them is NaN. Panics for an empty array.
#[cond=T != bool]
fn (&NdArray[]) min() -> T:
    return self.extreme(false)

--| The least number of each column or row.
#[cond=N == 2 and T == float]
fn (&NdArray[]) min(opts AxisOptions) -> Vector:
    return self.reduce(ReduceMin, opts.axis, 0, opts.skip_nan)

--| The greatest number, NaN when one of them is NaN. Panics for an empty array.
#[cond=T != bool]
fn (&NdArray[]) max() -> T:
    return self.extreme(true)

--| The greatest number of each column or row.
#[cond=N == 2 and T == float]
fn (&NdArray[]) max(opts AxisOptions) -> Vector:
    return self.reduce(ReduceMax, opts.axis, 0, opts.skip_nan)

#[cond=T != bool]
-fn (&NdArray[]) extreme(greatest bool) -> T:
    if self.len() == 0:
        panic('An empty array has no least or greatest number.')
    #if T == float:
        return extreme_(greatest, self.n_rows(), self.n_cols(), self.data, self.offset, self.row_step(),
            self.col_step())
    #else T == f32:
        return f32(self.to(float).extreme(greatest))
    #else:
        return self.reduce_all(if (greatest) ReduceMax else ReduceMin)

--| The index of the least number, the first one of equals. With a NaN it is the index of the first NaN. Panics for an
--| empty vector.
#[cond=N == 1 and T != bool]
fn (&NdArray[]) argmin() -> int:
    return self.arg_extreme(false)

--| The index of the greatest number, as `argmin`.
#[cond=N == 1 and T != bool]
fn (&NdArray[]) argmax() -> int:
    return self.arg_extreme(true)

#[cond=N == 1 and T != bool]
-fn (&NdArray[]) arg_extreme(greatest bool) -> int:
    if self.dims[0] == 0:
        panic('An empty array has no least or greatest number.')
    #if T == float:
        return arg_extreme_(greatest, self.dims[0], self.data, self.offset, 0, self.steps[0])
    #else T == f32:
        return self.to(float).arg_extreme(greatest)
    #else:
        return arg_extreme_int_(greatest, self.dims[0], self.data, self.offset, 0, self.steps[0])

--| The running sum: `[1  2  3]` gives `[1  3  6]`.
#[cond=N == 1 and T != bool]
fn (&NdArray[]) cumsum() -> Self:
    #if T == f32:
        return self.to(float).cumsum().to(f32)
    #else:
        res := self.like(T)
        #if T == float:
            cumsum_(self.dims[0], self.data, self.offset, 0, self.steps[0], res.data)
        #else:
            cumsum_int_(self.dims[0], self.data, self.offset, 0, self.steps[0], res.data)
        return res

--| The middle number, or the mean of the two in the middle. NaN when one of the numbers is NaN, and for an empty array.
#[cond=T == float]
fn (&NdArray[]) median() -> float:
    return self.quantile(0.5)

--| The median of each column or row.
#[cond=N == 2 and T == float]
fn (&NdArray[]) median(opts AxisOptions) -> Vector:
    return self.quantile(0.5, opts)

--| The number below which the share `p` of the numbers lies, from 0 to 1: 0.25 for the first quartile. Between two
--| numbers it is interpolated, as in NumPy, pandas and R.
#[cond=T == float]
fn (&NdArray[]) quantile(p float) -> float:
    -- Side by side, all numbers are one row.
    all := self.copy()
    res := []float{0}
    quantile_(check_share(p), 1, false, 1, self.len(), all.data, 0, 0, 1, all.data, res)
    return res[0]

--| The quantile of each column or row.
#[cond=N == 2 and T == float]
fn (&NdArray[]) quantile(p float, opts AxisOptions) -> Vector:
    if opts.axis != 0 and opts.axis != 1:
        panic('The axis of a matrix is 0 or 1, not %{opts.axis}.')
    res := zeros(self.dims[1 - opts.axis])
    line := []float(self.dims[opts.axis], 0.0)
    quantile_(check_share(p), opts.axis, opts.skip_nan, self.dims[0], self.dims[1], self.data, self.offset,
        self.steps[0], self.steps[1], line, res.data)
    return res

-fn check_share(p float) -> float:
    if !(p >= 0.0 and p <= 1.0):
        panic('A quantile is for a share from 0 to 1, not %{p}.')
    return p

--| The sum of the products of the numbers at the same place. Panics when the lengths differ.
#[cond=N == 1 and T == float]
fn (&NdArray[]) dot(o Vector) -> float:
    if o.dims[0] != self.dims[0]:
        panic('`dot` needs vectors of the same length, not %{self.dims[0]} and %{o.dims[0]}.')
    res := []float{0}
    dot_(1, self.dims[0], self.data, self.offset, 0, self.steps[0], o.data, o.offset, 0, o.steps[0], res)
    return res[0]

--| The matrix product. The number at a row and a column is the `dot` of that row of `self` and that column of `o`, up to
--| rounding.
--| Panics when `self` does not have as many columns as `o` has rows.
#[cond=N == 2 and T == float]
fn (&NdArray[]) matmul(o Self) -> Self:
    rows, inner, cols := self.dims[0], self.dims[1], o.dims[1]
    if o.dims[0] != inner:
        panic('`matmul` needs as many columns as the other matrix has rows, not %{inner} and %{o.dims[0]}.')
    res := zeros(rows, cols)
    depth := min(inner, BlockInner)
    tmp := []float(depth * (round_up(min(cols, BlockCols), TileCols) + round_up(min(rows, BlockRows), TileRows)), 0.0)
    -- It ends early only when the host asks the VM to stop or the fuel ran out, and the loop is where the VM stops.
    while !matmul_(rows, inner, cols, self.data, self.offset, self.steps[0], self.steps[1], o.data, o.offset,
        o.steps[0], o.steps[1], tmp, res.data):
        pass
    return res

--| The product of the matrix and a vector: the `dot` of each row with `v`.
#[cond=N == 2 and T == float]
fn (&NdArray[]) matmul(v Vector) -> Vector:
    if v.dims[0] != self.dims[1]:
        panic('`matmul` needs as many columns as the vector has numbers, not %{self.dims[1]} and %{v.dims[0]}.')
    res := zeros(self.dims[0])
    dot_(self.dims[0], self.dims[1], self.data, self.offset, self.steps[0], self.steps[1], v.data, v.offset, 0,
        v.steps[0], res.data)
    return res

--| Counts the numbers in `bins` ranges of the same width from the least number to the greatest. NaN is left out. When all
--| numbers are the same, the ranges cover one half below and above it. Panics without a number, for an
--| infinite one, and when the greatest minus the least is too large for a `float`.
#[cond=T == float]
fn (&NdArray[]) histogram(bins int) -> Histogram:
    if bins < 1:
        panic('A histogram needs at least one bin, not %{bins}.')
    xs := self.drop_nan()
    if xs.len() == 0:
        panic('A histogram needs at least one number.')
    lo, hi := xs.min(), xs.max()
    if !math.is_finite(lo) or !math.is_finite(hi):
        panic('A histogram needs finite numbers, not from %{lo} to %{hi}.')
    if !math.is_finite(hi - lo):
        panic('The numbers are too far apart for a histogram: the greatest minus the least does not fit in a `float`.')
    if lo == hi:
        lo, hi = lo - 0.5, hi + 0.5
    edges := linspace(lo, hi, bins + 1)
    counts := []int(bins, 0)
    histogram_(xs.data, edges.data, counts)
    return {counts: counts, edges: edges}

--| The numbers from the least to the greatest, with NaN at the end.
#[cond=N == 1 and T != bool]
fn (&NdArray[]) sorted() -> Self:
    #if T == f32:
        return self.to(float).sorted().to(f32)
    #else:
        res := self.copy()
        sort_(res.data)
        return res

--| The indexes that sort the numbers: `v[v.argsort()[0]]` is the least one. Equal numbers keep their order.
#[cond=N == 1 and T != bool]
fn (&NdArray[]) argsort() -> []int:
    #if T == f32:
        return self.to(float).argsort()
    #else:
        res := []int(self.dims[0], 0)
        argsort_(self.to_slice(), res)
        return res

#[cond=T != bool]
-fn (&NdArray[]) compare(op int, o &Self) -> NdArray[bool, N]:
    self.check_shape('compare', o)
    res := self.like(bool)
    compare_(op, self.n_rows(), self.n_cols(), self.data, self.offset, self.row_step(), self.col_step(), o.data,
        o.offset, o.row_step(), o.col_step(), res.data, 0, res.row_step(), res.col_step())
    return res

#[cond=T != bool]
-fn (&NdArray[]) compare(op int, k T) -> NdArray[bool, N]:
    res := self.like(bool)
    compare_scalar_(op, self.n_rows(), self.n_cols(), self.data, self.offset, self.row_step(), self.col_step(), k,
        res.data, 0, res.row_step(), res.col_step())
    return res

--| `a < b` of each pair of numbers, as a mask.
#[cond=T != bool]
fn (&NdArray[]) `<`(o &Self) -> NdArray[bool, N]:
    return self.compare(Lt, o)

--| `a < k` of each number, as a mask.
#[cond=T != bool]
fn (&NdArray[]) `<`(k T) -> NdArray[bool, N]:
    return self.compare(Lt, k)

#[cond=T == float or T == f32]
fn (&NdArray[]) `<`(k int) -> NdArray[bool, N]:
    return self.compare(Lt, T(k))

#[cond=T == f32]
fn (&NdArray[]) `<`(k float) -> NdArray[bool, N]:
    return self.compare(Lt, T(k))

--| `a <= b` of each pair of numbers, as a mask.
#[cond=T != bool]
fn (&NdArray[]) `<=`(o &Self) -> NdArray[bool, N]:
    return self.compare(Le, o)

--| `a <= k` of each number, as a mask.
#[cond=T != bool]
fn (&NdArray[]) `<=`(k T) -> NdArray[bool, N]:
    return self.compare(Le, k)

#[cond=T == float or T == f32]
fn (&NdArray[]) `<=`(k int) -> NdArray[bool, N]:
    return self.compare(Le, T(k))

#[cond=T == f32]
fn (&NdArray[]) `<=`(k float) -> NdArray[bool, N]:
    return self.compare(Le, T(k))

--| `a > b` of each pair of numbers, as a mask.
#[cond=T != bool]
fn (&NdArray[]) `>`(o &Self) -> NdArray[bool, N]:
    return self.compare(Gt, o)

--| `a > k` of each number, as a mask.
#[cond=T != bool]
fn (&NdArray[]) `>`(k T) -> NdArray[bool, N]:
    return self.compare(Gt, k)

#[cond=T == float or T == f32]
fn (&NdArray[]) `>`(k int) -> NdArray[bool, N]:
    return self.compare(Gt, T(k))

#[cond=T == f32]
fn (&NdArray[]) `>`(k float) -> NdArray[bool, N]:
    return self.compare(Gt, T(k))

--| `a >= b` of each pair of numbers, as a mask.
#[cond=T != bool]
fn (&NdArray[]) `>=`(o &Self) -> NdArray[bool, N]:
    return self.compare(Ge, o)

--| `a >= k` of each number, as a mask.
#[cond=T != bool]
fn (&NdArray[]) `>=`(k T) -> NdArray[bool, N]:
    return self.compare(Ge, k)

#[cond=T == float or T == f32]
fn (&NdArray[]) `>=`(k int) -> NdArray[bool, N]:
    return self.compare(Ge, T(k))

#[cond=T == f32]
fn (&NdArray[]) `>=`(k float) -> NdArray[bool, N]:
    return self.compare(Ge, T(k))

--| `a == b` of each pair of numbers, as a mask. For one `bool` use `equal`.
#[cond=T != bool]
fn (&NdArray[]) `==`(o &Self) -> NdArray[bool, N]:
    return self.compare(Eq, o)

--| `a == k` of each number, as a mask.
#[cond=T != bool]
fn (&NdArray[]) `==`(k T) -> NdArray[bool, N]:
    return self.compare(Eq, k)

#[cond=T == float or T == f32]
fn (&NdArray[]) `==`(k int) -> NdArray[bool, N]:
    return self.compare(Eq, T(k))

#[cond=T == f32]
fn (&NdArray[]) `==`(k float) -> NdArray[bool, N]:
    return self.compare(Eq, T(k))

--| `a != b` of each pair of numbers, as a mask.
#[cond=T != bool]
fn (&NdArray[]) `!=`(o &Self) -> NdArray[bool, N]:
    return self.compare(Ne, o)

--| `a != k` of each number, as a mask.
#[cond=T != bool]
fn (&NdArray[]) `!=`(k T) -> NdArray[bool, N]:
    return self.compare(Ne, k)

#[cond=T == float or T == f32]
fn (&NdArray[]) `!=`(k int) -> NdArray[bool, N]:
    return self.compare(Ne, T(k))

#[cond=T == f32]
fn (&NdArray[]) `!=`(k float) -> NdArray[bool, N]:
    return self.compare(Ne, T(k))

--| Whether each pair of answers is the same, as a mask.
#[cond=T == bool]
fn (&NdArray[]) `==`(o &Self) -> NdArray[bool, N]:
    return self.logic(Same, o)

#[cond=T == bool]
fn (&NdArray[]) `!=`(o &Self) -> NdArray[bool, N]:
    return self.logic(Differ, o)

--| Whether both arrays have the same shape and the same numbers. A NaN is not equal to a NaN.
fn (&NdArray[]) equal(o Self) -> bool:
    if self.n_rows() != o.n_rows() or self.n_cols() != o.n_cols():
        return false
    return (self.* == o).all()

--| Whether both arrays have the same shape and no two numbers are further apart than `tolerance`.
#[cond=T == float]
fn (&NdArray[]) close_to(o Self, tolerance float) -> bool:
    if self.n_rows() != o.n_rows() or self.n_cols() != o.n_cols():
        return false
    -- Equal infinities have no difference.
    return ((self.* - o).abs() <= tolerance).either(self.* == o).all()

--| Whether each number is NaN, which stands for a missing number.
#[cond=T == float or T == f32]
fn (&NdArray[]) is_nan() -> NdArray[bool, N]:
    return self.* != self.*

--| The numbers that are not NaN, row by row.
#[cond=T == float or T == f32]
fn (&NdArray[]) drop_nan() -> NdArray[T, 1]:
    return self.select(self.* == self.*)

--| The array with `x` in the place of each NaN.
#[cond=T == float or T == f32]
fn (&NdArray[]) fill_nan(x T) -> Self:
    return where(self.is_nan(), x, self.*)

#[cond=T == f32]
fn (&NdArray[]) fill_nan(x float) -> Self:
    return self.fill_nan(f32(x))

#[cond=T != bool]
-fn (&NdArray[]) select(mask NdArray[bool, N]) -> NdArray[T, 1]:
    self.check_shape('select from', &mask)
    out := blank(T, mask.count())
    select_(self.n_rows(), self.n_cols(), mask.data, mask.offset, mask.row_step(), mask.col_step(), self.data,
        self.offset, self.row_step(), self.col_step(), out)
    return wrap(out)

--| The numbers where the mask is true, as a new vector: `v[v > 1]`, `m[m > 1]`. They are not a view.
#[cond=T != bool]
fn (&NdArray[]) @index(mask NdArray[bool, N]) -> NdArray[T, 1]:
    return self.select(mask)

--| Writes `x` where the mask is true: `v[v < 0] = 0`.
#[cond=T != bool]
fn (&&NdArray[]) @set_index(mask NdArray[bool, N], x T):
    self.check_shape('select from', &mask)
    k := self.repeat(x)
    where_(self.n_rows(), self.n_cols(), mask.data, mask.offset, mask.row_step(), mask.col_step(), k.data, 0, 0, 0,
        self.data, self.offset, self.row_step(), self.col_step(), self.data, self.offset, self.row_step(),
        self.col_step())

#[cond=T == float or T == f32]
fn (&&NdArray[]) @set_index(mask NdArray[bool, N], x int):
    self[mask] = T(x)

#[cond=T == f32]
fn (&&NdArray[]) @set_index(mask NdArray[bool, N], x float):
    self[mask] = T(x)

--| The rows where the mask is true, as a new matrix: `m.filter_rows(m[.., 0] > 1)`.
#[cond=N == 2 and T != bool]
fn (&NdArray[]) filter_rows(mask Mask) -> Self:
    if mask.dims[0] != self.dims[0]:
        panic('The mask has %{mask.dims[0]} elements, the matrix %{self.dims[0]} rows.')
    n := mask.count()
    out := blank(T, n * self.dims[1])
    -- Each element of the mask stands for a whole row.
    select_(self.dims[0], self.dims[1], mask.data, mask.offset, mask.steps[0], 0, self.data, self.offset, self.steps[0],
        self.steps[1], out)
    return wrap(out, n, self.dims[1])

--| Whether an element is true.
#[cond=T == bool]
fn (&NdArray[]) any() -> bool:
    return self.count() > 0

--| Whether every element is true. An empty mask gives `true`.
#[cond=T == bool]
fn (&NdArray[]) all() -> bool:
    return self.count() == self.len()

--| The number of elements that are true.
#[cond=T == bool]
fn (&NdArray[]) count() -> int:
    return count_(self.n_rows(), self.n_cols(), self.data, self.offset, self.row_step(), self.col_step())

--| The mask with `true` and `false` exchanged.
#[cond=T == bool]
fn (&NdArray[]) negate() -> Self:
    off := self.like(T)
    return self.logic(Same, &off)

--| True where both masks are: `(v > 1).both(v < 5)`.
#[cond=T == bool]
fn (&NdArray[]) both(o Self) -> Self:
    return self.logic(Both, &o)

--| True where one of the masks is, or both are.
#[cond=T == bool]
fn (&NdArray[]) either(o Self) -> Self:
    return self.logic(Either, &o)

#[cond=T == bool]
-fn (&NdArray[]) logic(op int, o &Self) -> Self:
    self.check_shape('combine', o)
    res := self.like(T)
    logic_(op, self.n_rows(), self.n_cols(), self.data, self.offset, self.row_step(), self.col_step(), o.data, o.offset,
        o.row_step(), o.col_step(), res.data, 0, res.row_step(), res.col_step())
    return res

-- The array that `where` takes from: an array of the shape of the mask.
-fn choose(mask &NdArray[bool, %N], a &NdArray[%T, N], b &NdArray[T, N]) -> NdArray[T, N]:
    mask.check_shape('choose from', a)
    mask.check_shape('choose from', b)
    res := mask.like(T)
    where_(mask.n_rows(), mask.n_cols(), mask.data, mask.offset, mask.row_step(), mask.col_step(), a.data, a.offset,
        a.row_step(), a.col_step(), b.data, b.offset, b.row_step(), b.col_step(), res.data, 0, res.row_step(),
        res.col_step())
    return res

--| The numbers of `a` where the mask is true, and of `b` elsewhere. Each can be an array or one number:
--| `numeric.where(v > 0, v, 0)`. Two numbers give `float`: for `int` write `mask.to(int)`.
fn where(mask NdArray[bool, %N], a NdArray[%T, N], b NdArray[T, N]) -> NdArray[T, N]:
    return choose(&mask, &a, &b)

fn where(mask NdArray[bool, %N], a NdArray[%T, N], b T) -> NdArray[T, N]:
    k := mask.repeat(b)
    return choose(&mask, &a, &k)

fn where(mask NdArray[bool, %N], a float, b NdArray[float, N]) -> NdArray[float, N]:
    k := mask.repeat(a)
    return choose(&mask, &k, &b)

fn where(mask NdArray[bool, %N], a f32, b NdArray[f32, N]) -> NdArray[f32, N]:
    k := mask.repeat(a)
    return choose(&mask, &k, &b)

fn where(mask NdArray[bool, %N], a float, b NdArray[f32, N]) -> NdArray[f32, N]:
    return where(mask, f32(a), b)

fn where(mask NdArray[bool, %N], a NdArray[f32, N], b float) -> NdArray[f32, N]:
    return where(mask, a, f32(b))

fn where(mask NdArray[bool, %N], a int, b NdArray[int, N]) -> NdArray[int, N]:
    k := mask.repeat(a)
    return choose(&mask, &k, &b)

fn where(mask NdArray[bool, %N], a float, b float) -> NdArray[float, N]:
    k := mask.repeat(a)
    l := mask.repeat(b)
    return choose(&mask, &k, &l)

#[cond=T == float]
-fn (&NdArray[]) unary(op int) -> Self:
    res := self.like(T)
    unary_(op, self.n_rows(), self.n_cols(), self.data, self.offset, self.row_step(), self.col_step(), res.data, 0,
        res.row_step(), res.col_step())
    return res

--| The square root of each number, NaN for a negative one.
#[cond=T == float]
fn (&NdArray[]) sqrt() -> Self:
    return self.unary(Sqrt)

--| `e` to the power of each number.
#[cond=T == float]
fn (&NdArray[]) exp() -> Self:
    return self.unary(Exp)

--| The natural logarithm of each number.
#[cond=T == float]
fn (&NdArray[]) ln() -> Self:
    return self.unary(Ln)

#[cond=T == f32]
fn (&NdArray[]) abs() -> Self:
    return self.to(float).abs().to(f32)

#[cond=T == int]
fn (&NdArray[]) abs() -> Self:
    return where(self.* < 0, -self.*, self.*)

--| Each number without its sign.
#[cond=T == float]
fn (&NdArray[]) abs() -> Self:
    return self.unary(Abs)

--| Each number rounded to a whole one, halves away from zero.
#[cond=T == float]
fn (&NdArray[]) round() -> Self:
    return self.unary(Round)

--| Each number rounded down.
#[cond=T == float]
fn (&NdArray[]) floor() -> Self:
    return self.unary(Floor)

--| Each number rounded up.
#[cond=T == float]
fn (&NdArray[]) ceil() -> Self:
    return self.unary(Ceil)

--| The array with the numbers below `lo` raised to it and those above `hi` lowered to it. NaN stays.
#[cond=T != bool]
fn (&NdArray[]) clip(lo T, hi T) -> Self:
    if !(lo <= hi):
        panic('`clip` needs a lower limit that is not above the upper one, not %{lo} and %{hi}.')
    return where(self.* < lo, lo, where(self.* > hi, hi, self.*))

#[cond=T == f32]
fn (&NdArray[]) clip(lo float, hi float) -> Self:
    return self.clip(f32(lo), f32(hi))

--| The array with `f` of each number. It runs `f` in the script, so arithmetic on the whole array is faster where it can
--| do the work.
#[cond=T != bool]
fn (&NdArray[]) map(f fn(T) -> T) -> Self:
    res := self.copy()
    for 0..res.data.len() |i|:
        res.data[i] = f(res.data[i])
    return res

-- `for v |x|:` goes over the numbers of a vector.
#[cond=N == 1]
fn (&NdArray[]) iterator() -> int:
    return 0

#[cond=N == 1]
fn (&NdArray[]) next(idx &int) -> ?T:
    i := idx.*
    if i >= self.dims[0]:
        return none
    idx.* = i + 1
    return self.data[self.offset + i * self.steps[0]]

--| The numbers with up to 6 significant digits, a line for each row, in columns that line up. A dimension longer than 20
--| shows its first and last 5 with `...` between them. `print(a)` uses it.
fn (&NdArray[]) text() -> str:
    if self.len() == 0:
        return '[] of the shape %{self.shape_text()}'
    #if T == bool:
        return text_mask_(self.n_rows(), self.n_cols(), self.data, self.offset, self.row_step(), self.col_step())
    #else:
        return text_(self.n_rows(), self.n_cols(), self.data, self.offset, self.row_step(), self.col_step())
