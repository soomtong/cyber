-- A `str` parameter is lent by the caller. A read copies nothing, and the function copies what it keeps, replaces or
-- moves, so the caller's string does not change.
use test

type Box:
    s str
fn id(s str) -> str:
    return s
fn boxed(s str) -> Box:
    return Box{s: s}
fn moved(s str) -> Box:
    return Box{s: move s}
fn moved_if(s str, c bool) -> str:
    if c:
        b := Box{s: move s}
        return b.s
    return 'kept'
fn sunk(sink s str) -> str:
    return s
fn pass_sink(s str) -> str:
    return sunk(s)
fn replaced(s str) -> str:
    s = s + '!'
    return s
fn borrow_ex(s str) -> str:
    b := &&s
    b.* = b.* + '?'
    return s
generator fn gen(s str) -> int:
    yield s.len()
    yield s.len() + 1
fn cap(s str) -> Func[fn() -> str]:
    return fn() -> str => s
fn (&Box) with(s str) -> str:
    return self.s + s
fn rec(s str, n int) -> str:
    if n == 0: return s
    return rec(s, n - 1)

a := 'hello' + ' world, a long string here for heap'
test.eq(id(a), a)
test.eq(boxed(a).s, a)
test.eq(moved(a).s, a)
test.eq(moved_if(a, true), a)
test.eq(moved_if(a, false), 'kept')
test.eq(pass_sink(a), a)
test.eq(replaced(a), a + '!')
test.eq(borrow_ex(a), a + '?')
test.eq(cap(a)(), a)
b := Box{s: a + '1'}
test.eq(b.with(a), a + '1' + a)
test.eq(rec(a, 3), a)
test.eq(id(a + '2'), a + '2')
g := gen(a + 'g')
test.eq(g.next().?, 41)
test.eq(g.next().?, 42)
test.eq(a, 'hello world, a long string here for heap')

-- A value taken from a multiple assignment is released by the caller after the call.
type Bag:
    n int
    s str
fn (&&Bag) @set_index(i int, v int):
    self.n = v
fn (&&Bag) @set_index(i int, v str):
    self.s = v
bag := Bag{n: 0, s: ''}
bag[0], bag[1] = 3, 'bag' + 'ged'
test.eq('bagged', bag.s)

-- A `^T` parameter can be moved and replaced too: the function moves or replaces its own reference.
type N:
    v int
type H:
    n ^N
fn take(p ^N) -> H:
    return H{n: move p}
fn repl(p ^N) -> int:
    p = ^N{v: 9}
    return p.v
r := ^N{v: 1}
test.eq(take(r).n.v, 1)
test.eq(repl(r), 9)
test.eq(r.v, 1)

-- A later argument that moves the local lent to an earlier one: the earlier argument is a copy made before the move.
fn big(n int, c str) -> str:
    r := ''
    for 0..n |i|:
        r += c
    return r
fn eat(sink s str) -> int:
    return s.len()
fn two(s str, n int) -> int:
    u := big(40, 'Q')
    return (if (s == big(5, 'ab')) 1000 else 0) + n
fn mv_later() -> int:
    x := big(5, 'ab')
    return two(x, eat(move x))
fn mv_later_sink() -> int:
    y := big(5, 'ab')
    return two(y, eat(y))
test.eq(mv_later(), 1010)
test.eq(mv_later_sink(), 1010)

global live int = 0
type R:
    id int
fn (&R) @deinit():
    live -= 1
fn mk(id int) -> ^R:
    live += 1
    return ^R{id: id}
fn eat_r(sink r ^R) -> int:
    return r.id
fn two_r(r ^R, n int) -> int:
    u := mk(77)
    return live * 1000 + r.id * 100 + n
fn mv_later_r() -> int:
    x := mk(5)
    return two_r(x, eat_r(move x))
test.eq(mv_later_r(), 2505)
test.eq(live, 0)

-- An inlined function that reads its parameter after a copy of it ends.
fn same(s str, want str) -> bool:
    if true:
        t := s
    u := big(56, 'Z')
    return s == want
fn same_loop(a str, b str) -> bool:
    ok := true
    for 0..2:
        ok = ok and same(a + b, a + b)
    return ok
test.eq(same_loop(big(3, 'abcdefgh'), big(4, 'abcdefgh')), true)

-- A copy whose address goes to a call that returns a pointer into it is not read from its source.
fn idx_copy(n int) -> int:
    s := 'abc' + 'def'
    t := s
    o := [3]int{n, 2, 3}
    z := o
    r := &z[1]
    o = [3]int{7, 8, 9}
    test.eq(t, 'abcdef')
    return r.*
test.eq(idx_copy(1), 2)

--cytest: pass
