use test

-- An argument that is a place keeps the value that it had in its turn, also when a later argument adds a statement
-- (`?else`, an `if` expression), which runs the arguments before it first (N-212).
global G int = 1

type Pos:
    x int
    y int

type Node:
    pos Pos
    n int

fn inc(x &int) -> int:
    x.* += 1
    return x.*

fn incg() -> int:
    G += 1
    return G

fn (&&Pos) step() -> int:
    self.x += 1
    return self.x

fn bump(n ^Node) -> int:
    n.n += 1
    n.pos.x += 1
    return n.n

fn grow(xs &&[]int) -> int:
    xs.* = {100, 200}
    return xs.len()

fn opt(k int) -> ?int:
    if k > 3: return none
    return k

fn three(a int, b int, c int) -> str:
    return '%{a} %{b} %{c}'

fn at(p Pos, b int, c int) -> str:
    return '%{p.x},%{p.y} %{b} %{c}'

fn gen(a %T, b int, c int) -> str:
    return '%{a} %{b} %{c}'

fn locals(c bool):
    y := 1
    test.eq('1 2 9', three(y, inc(&y), opt(6) ?else 9))
    test.eq('2 3 4', three(y, inc(&y), if (c) 4 else 5))
    test.eq('3 4 9', gen(y, inc(&y), opt(6) ?else 9))
    b := &y
    test.eq('4 5 9', three(y, inc(b), opt(6) ?else 9))
    test.eq('5 6 9', three(b.*, inc(b), opt(6) ?else 9))
    -- The statement comes first: nothing has changed before it.
    test.eq('6 3 7', three(y, opt(3) ?else 9, inc(&y)))
locals(true)

fn places():
    p := Pos{x: 1, y: 2}
    test.eq('1 2 9', three(p.x, p.step(), opt(6) ?else 9))
    test.eq('2,2 3 9', at(p, p.step(), opt(6) ?else 9))
    n := ^Node{pos: p, n: 1}
    m := n
    test.eq('1 2 9', three(n.n, bump(n), opt(6) ?else 9))
    test.eq('2 3 9', three(n.n, bump(m), opt(6) ?else 9))
    test.eq('5,2 4 9', at(n.pos, bump(m), opt(6) ?else 9))
    xs := {1, 2, 3}
    test.eq('1 2 9', three(xs[0], grow(&&xs), opt(6) ?else 9))
places()

fn globals():
    test.eq('1 2 9', three(G, incg(), opt(6) ?else 9))
    test.eq(2 + 3 + 9, G + (incg() + (opt(6) ?else 9)))
globals()

-- The function pointer is read before the arguments too.
fn one(k int) -> int: return 1000 + k
fn two(k int) -> int: return 2000 + k

fn swap(f &&fn(int) -> int) -> int:
    f.* = two
    return 5

fn callee():
    var f fn(int) -> int = one
    test.eq(1005, f(swap(&&f)))
    test.eq(2005, f(5))
callee()

-- A reference among the arguments does not move the others out of their order.
type Res:
    id int

fn renew(r &&^Res) -> int:
    r.* = ^Res{id: r.id + 1}
    return r.id

fn four(a int, b int, r ^Res, c int) -> str:
    return '%{a} %{b} %{r.id} %{c}'

fn mixed():
    y := 1
    r := ^Res{id: 1}
    test.eq('1 2 1 2', four(y, inc(&y), r, renew(&&r)))
    test.eq('2 3 2 3', four(y, inc(&y), r, renew(&&r)))
mixed()

-- The place is found in the code of the later arguments, not in their text: a comment, a raw string and a string in an
-- interpolation can have quotes and braces.
fn size(s str) -> int:
    return s.len()

fn texts():
    y := 1
    test.eq('1 9 9', three(y, size(`it's`) + inc(&y) + 3, opt(5) ?else 9))
    test.eq('2 6 9', three(y, 3 + -- it's a comment
        inc(&y), opt(5) ?else 9))
    test.eq('3 7 9', three(y, size('%{size('}')}{') + inc(&y) + 1, opt(5) ?else 9))
texts()

-- Two shared borrows can point to the same value.
fn aliased(a &int, b &int) -> str:
    return three(a.*, inc(b), opt(5) ?else 9)
fn shared():
    y := 1
    test.eq('1 2 9', aliased(&y, &y))
shared()

-- A place behind a reference that is in a field of a borrowed value.
type Owner:
    p ^Node

fn (&Owner) go(q ^Node) -> str:
    return three(self.p.n, bump(q), opt(5) ?else 9)

fn through():
    q := ^Node{pos: Pos{x: 1, y: 1}, n: 1}
    o := Owner{p: q}
    test.eq('1 2 9', o.go(q))
through()

--cytest: pass
