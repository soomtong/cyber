use test

-- Counted pointers (`^T`), strings and structs that own them in functions that run their own code (with
-- `-Dno-inline` the code generated through the MIR, `src/mir_bc.zig`): `lift`, `retain`, the release at the
-- end of a local and string literals.

type Node:
    val  int
    next ?^Node

type Counter:
    n int

drops := ^Counter{n: 0}

type Res:
    id    int
    count ^Counter

fn (&Res) @deinit():
    self.count.n += self.id

fn greet(name str, punct str) -> str:
    s := 'Hello, ' + name
    return s + punct

test.eq(greet('MIR', '!'), 'Hello, MIR!')

fn node(val int) -> ^Node:
    return ^Node{val: val, next: none}

fn sum2(a ^Node, b ^Node) -> int:
    -- A copy of a `^T` local is a `retain`, its end a `release`.
    c := a
    d := b
    return c.val + d.val

n1 := node(3)
n2 := node(4)
test.eq(sum2(n1, n2), 7)
test.eq(n1.val, 3)

fn bump(n ^Node, by int) -> int:
    n.val += by
    m := n
    m.val *= 2
    return n.val

test.eq(bump(n1, 2), 10)
test.eq(n1.val, 10)

-- The last release runs the destructor, which is script code.
fn make_and_drop(c ^Counter, id int) -> int:
    r := ^Res{id: id, count: c}
    r2 := r
    return r2.id

test.eq(make_and_drop(drops, 5), 5)
test.eq(drops.n, 5)
test.eq(make_and_drop(drops, 7), 7)
test.eq(drops.n, 12)

-- A boxed scalar, and a struct moved into a box.
fn boxed(v int) -> int:
    b := ^int(v)
    b.* += 1
    return b.*

test.eq(boxed(41), 42)

fn lifted(c ^Counter) -> int:
    r := Res{id: 2, count: c}
    b := ^r
    return b.id

-- `Res` has a `@deinit` and no `@copy`, so `^r` moves `r` and the destructor runs once (N-260).
test.eq(lifted(drops), 2)
test.eq(drops.n, 14)

-- Slices: built, passed and returned.
fn squares(n int) -> []int:
    res := []int{}
    for 0..n |i|:
        res << i * i
    return res

fn total(xs []int) -> int:
    t := 0
    for xs |x|:
        t += x
    return t

test.eq(total(squares(4)), 14)

fn pick(a str, b str, first bool) -> str:
    if first:
        return a
    return b

test.eq(pick('a', 'b', false), 'b')
test.eq(pick('x' + 'y', 'z', true), 'xy')

--cytest: pass
