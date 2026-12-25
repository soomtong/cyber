use test

-- A grid with `@index_addr`: read, write, `+=` and a borrow go through the place.
type Grid[T Any]:
    cols int
    cells []T

fn (scope &Grid[]) @index_addr(r int, c int) -> scope &T:
    return &self.cells[r * self.cols + c]

g := Grid[str]{cols: 2, cells: {'a', 'b', 'c', 'd'}}
test.eq(g[1, 0], 'c')
g[0, 1] = 'B'
g[1, 1] += '!'
test.eq(g.cells, {'a', 'B', 'c', 'd!'})
p := &g[1, 0]
test.eq(p.*, 'c')

-- `@index` and `@set_index` with three indexes.
type Cube:
    n    int
    data []int

fn (&Cube) @index(x int, y int, z int) -> int:
    return self.data[(x * self.n + y) * self.n + z]

fn (&&Cube) @set_index(x int, y int, z int, v int):
    self.data[(x * self.n + y) * self.n + z] = v

cube := Cube{n: 2, data: []int(8, 0)}
cube[1, 0, 1] = 5
cube[1, 0, 1] += 2
test.eq(cube[1, 0, 1], 7)
test.eq(cube.data[5], 7)
i := 0
fn next(i &&int) -> int:
    i.* += 1
    return i.*
-- Each index is evaluated once, left to right.
cube[next(&&i) - 1, next(&&i) - 2, 0] += 1
test.eq(cube[0, 0, 0], 1)
test.eq(i, 2)

--cytest: pass
