use test

-- A borrow at a computed index after an operand that runs code could not be checked while a local kept it, since
-- the index was computed before that code (N-222). A call that returns a borrow now runs at its turn (N-223), so the
-- index is computed after it and the borrow is checked.
type It:
    s str
type W2:
    a &It
    b &It
fn mk(s str) -> It:
    return It{s: s.concat('!')}
fn elem(scope a &It) -> scope &It:
    return a
fn main():
    xs := [][]It{{mk('a')}, {mk('b')}}
    ys := xs
    k := 0
    v := W2{a: elem(&ys[0][0]), b: &ys[k + 1][0]}
    test.eq('b!', v.b.s)
    test.eq('a!', v.a.s)

--cytest: pass
