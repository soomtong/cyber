-- Call arguments to overloads: an exact match or a more specific candidate decides, not the declaration order.
use test

fn get() -> int:
    return 3
fn get_opt() -> ?int:
    return 4
fn mk() -> str:
    return 'a' + 'b'

fn h(x ?int) -> str:
    return 'option'
fn h(x !int) -> str:
    return 'result'

fn k(x ?int) -> str:
    return 'opt'
fn k(x int) -> str:
    return 'int'

fn s(x ?str) -> str:
    return 'opt'
fn s(x str) -> str:
    return x

-- The exact match.
test.eq(h(get_opt()), 'option')
test.eq(k(get()), 'int')
test.eq(k(get_opt()), 'opt')
-- A conversion written out.
test.eq(h(?int(get())), 'option')
test.eq(h(as[!int] get()), 'result')
-- Nested calls of overloads.
test.eq(s(s(s(s(s(s(s(s(s(s(s(s(s(s(s(s(s(s(s(s(mk())))))))))))))))))))), 'ab')
-- A method call.
xs := {1, 2, 3}
test.eq(k(xs.len()), 'int')

-- A call argument that returns a borrow of one of two places: checking the call does not keep the owners.
type View:
    a &int
    n int
fn id(scope p &int) -> scope &int:
    return p
fn m(x &int) -> int:
    return x.*
fn m(x ?int) -> int:
    return 0
a := 1
b := 2
w := View{a: &a, n: 0}
begin:
    z := 5
    w = View{a: &a, n: m(id(if (a == 1) &z else &b))}
    test.eq(w.n, 5)
test.eq(w.a.*, 1)

--cytest: pass
