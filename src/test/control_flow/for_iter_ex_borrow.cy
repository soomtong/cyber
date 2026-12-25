use test

-- `for xs |&&x|` changes the elements in place (N-123).
type Dir:
    path str
    n    int

dirs := []Dir{{path: '/r/a', n: 1}, {path: '/r/b', n: 2}}
for dirs |&&d|:
    d.path = d.path[3..]
    d.n += 10
test.eq(dirs[0].path, 'a')
test.eq(dirs[1].n, 12)

-- With the index, and on an `Array`.
arr := Array[Dir]{{path: 'x', n: 5}, {path: 'y', n: 6}}
for arr |i, &&d|:
    d.path = '%{i}' + d.path
    d.n *= 2
test.eq(arr[0].path, '0x')
test.eq(arr[1].n, 12)

-- A field of a variable, and elements that are no structs.
type Tree:
    dirs []Dir
    sizes []int

t := Tree{dirs: {{path: 'p', n: 0}}, sizes: {1, 2, 3}}
for t.dirs |&&d|:
    d.n = 7
for t.sizes |&&s|:
    s.* += 1
test.eq(t.dirs[0].n, 7)
test.eq(t.sizes, {2, 3, 4})

-- Nested loops, and a method of the receiver.
fn (&&Tree) grow():
    for self.sizes |s|:
        for self.dirs |&&d|:
            d.n += s
t.grow()
test.eq(t.dirs[0].n, 7 + 2 + 3 + 4)

-- A borrowed list as a parameter.
fn reset(ds &&[]Dir):
    for ds |&&d|:
        d.n = 0
reset(&&dirs)
test.eq(dirs[1].n, 0)

-- `break` and `continue` work as in other loops; an empty list runs no iteration.
n := 0
for dirs |&&d|:
    if d.path == 'a':
        continue
    d.n = 99
    break
test.eq(dirs[1].n, 99)
empty := []Dir{}
for empty |&&d|:
    n += 1
test.eq(n, 0)

-- A copy of an element can change as a whole, or as a new variable.
for dirs |d|:
    d = Dir{path: 'z', n: 0}
    test.eq(d.path, 'z')
for dirs |d|:
    e := d
    e.n = 3
    test.eq(e.n, 3)
test.eq(dirs[0].path, 'a')

-- A vector, and a list behind a reference.
v := [3]int{1, 2, 3}
for v |&&x|:
    x.* *= 10
test.eq(v[2], 30)
type Box:
    items []int
b := ^Box{items: {1, 2}}
for b.items |&&x|:
    x.* = 0
test.eq(b.items, {0, 0})

-- The hidden index of an inner loop hides the outer one.
outer := []int{1, 2}
inner := []int{10, 20}
for outer |&&o|:
    for inner |&&x|:
        x.* += o.*
    o.* *= 100
test.eq(outer, {100, 200})
test.eq(inner, {13, 23})

-- A copy assigned as a whole is no copy of an element; a write through a reference in the copy changes what the
-- element refers to, and a list in the copy shares its buffer with the element.
type Node:
    n int
type Ref:
    p ^Node
    items []int
refs := []Ref{{p: ^Node{n: 1}, items: {1}}}
for refs |r|:
    r.p.n = 2
    r.items[0] = 9
test.eq(refs[0].p.n, 2)
test.eq(refs[0].items[0], 9)
for dirs |d|:
    d = Dir{path: 'w', n: 0}
    d.n = 4
    test.eq(d.n, 4)

type Grid:
    v [2]int
grids := []^Grid{^Grid{v: {1, 2}}}
for grids |g|:
    g.v[0] = 3
test.eq(grids[0].v[0], 3)

-- A lambda loops over a list that it captures.
fn bump() -> []int:
    xs := []int{1, 2}
    f := fn():
        for xs |&&x|:
            x.* += 1
    f()
    return xs
test.eq(bump(), {2, 3})

--cytest: pass
