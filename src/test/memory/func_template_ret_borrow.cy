use test

-- A borrow that an expanded template or a constant function returns points into the `scope` argument (N-297).
type P:
    xs []int
fn first[X Any](scope p &P) -> scope &int:
    return &p.xs[0]
fn second(scope p &P) -> scope &int:
    return &p.xs[1]
const Second = second
fn through(scope p &P) -> scope &int:
    return first[int](p)
fn through_const(scope p &P) -> scope &int:
    return Second(p)

p := P{xs: {1, 2, 3}}
if true:
    r := first[int](&p)
    test.eq(1, r.*)
p.xs = {4, 5, 6, 7}
test.eq(4, through(&p).*)
test.eq(5, through_const(&p).*)
--cytest: pass
