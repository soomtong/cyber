use test

-- A range among several indexes is a `Range` value for the index operator of a user type: `g[0..2, 1]`. A range
-- without a start starts at 0 and one without an end ends at `int.max`. `Range.within(n)` puts that end at `n`.

type Grid:
    rows int
    cols int
    d    []float

fn Grid::new(rows int, cols int) -> Grid:
    var d []float = {}
    for 0..rows*cols |i|:
        d += float(i)
    return {rows: rows, cols: cols, d: d}

fn (&Grid) @index(r int, c int) -> float:
    return self.d[r*self.cols + c]

fn (&Grid) @index(r Range, c int) -> []float:
    rr := r.within(self.rows)
    var out []float = {}
    for rr.start..rr.end |i|:
        out += self.d[i*self.cols + c]
    return out

fn (&Grid) @index(r int, c Range) -> []float:
    cc := c.within(self.cols)
    return self.d[r*self.cols + cc.start..r*self.cols + cc.end]

fn (&&Grid) @set_index(r Range, c int, v float):
    rr := r.within(self.rows)
    for rr.start..rr.end |i|:
        self.d[i*self.cols + c] = v

-- A template type takes a `Range` the same way.
type Rows[T Any]:
    cols int
    d    []T

fn (&Rows[]) @index(r Range, c int) -> []T:
    rr := r.within(self.d.len() / self.cols)
    var out []T = {}
    for rr.start..rr.end |i|:
        out += self.d[i*self.cols + c]
    return out

-- A range alone in an assignment is a `Range` value too: `t[1..] = v`.
type Line:
    d []float

fn (&&Line) @set_index(r Range, v float):
    rr := r.within(self.d.len())
    for rr.start..rr.end |i|:
        self.d[i] = v

global calls int = 0

fn two() -> int:
    calls += 1
    return 2

fn main():
    var g Grid = Grid.new(3, 4)
    test.eq(6.0, g[1, 2])
    test.eq_slice({1.0, 5.0}, g[0..2, 1])
    test.eq_slice({3.0, 7.0, 11.0}, g[.., 3])
    test.eq_slice({4.0, 8.0}, g[1.., 0])
    test.eq_slice({0.0, 4.0}, g[..2, 0])
    test.eq_slice({0.0, 4.0}, g[0..=1, 0])
    test.eq_slice({8.0, 9.0, 10.0, 11.0}, g[2, ..])
    test.eq_slice({9.0, 10.0}, g[2, 1..3])

    g[.., 0] = -1.0
    test.eq_slice({-1.0, -1.0, -1.0}, g[.., 0])
    -- The bounds are evaluated once.
    g[0..two(), 1] = 20.0
    test.eq_slice({20.0, 20.0, 9.0}, g[.., 1])
    test.eq(1, calls)

    -- Through a borrow and a reference.
    b := &g
    test.eq_slice({2.0, 6.0, 10.0}, b[.., 2])
    r := ^Grid.new(2, 2)
    test.eq_slice({1.0, 3.0}, r[.., 1])

    rows := Rows[str]{cols: 2, d: {'a', 'b', 'c', 'd'}}
    test.eq_slice({'b', 'd'}, rows[.., 1])

    var line Line = {d: {0.0, 0.0, 0.0}}
    line[1..] = 1.0
    test.eq_slice({0.0, 1.0, 1.0}, line.d)
    line[..1] = 2.0
    line[..] = 3.0
    test.eq_slice({3.0, 3.0, 3.0}, line.d)

    -- `within` on its own.
    test.eq(5, (2..int.max).within(5).end)
    test.eq(3, (1..3).within(5).end)

--cytest: pass
