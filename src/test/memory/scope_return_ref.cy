use test

-- A `scope` function returns borrows of places in its `scope` parameter, or behind the reference that the parameter
-- is or points to (N-12). The caller checks that target while it keeps the result.
type H:
    xs []int
    n  int

fn (scope &H) first() -> scope &int:
    return &self.xs[0]

fn first_of(scope hr &^H) -> scope &int:
    return &hr.xs[0]

fn first_via(scope hr &^H) -> scope &int:
    return hr.first()

fn first_again(scope hr &^H) -> scope &int:
    return first_of(hr)

fn first_kept(scope hr &^H) -> scope &int:
    r := &hr.xs[0]
    return r

fn first_ref(scope h ^H) -> scope &int:
    return &h.xs[0]

fn same(scope hr &^H) -> scope &^H:
    return hr

-- A struct that holds a copy of a reference keeps its target alive: it is no borrow behind it.
type W:
    h ^H

type It:
    w &W
    cur ^H

fn (scope &W) iter() -> scope It:
    return It{w: self, cur: self.h}

-- A copy of the `scope` parameter points where the parameter does.
fn first_copy(scope hr &^H) -> scope &int:
    hr2 := hr
    return &hr2.xs[0]

h := ^H{xs: {1, 2}, n: 3}
w := W{h: h}
test.eq(3, w.iter().cur.n)
test.eq(1, first_copy(&h).*)
h2 := h
test.eq(1, h.first().*)
test.eq(1, first_of(&h).*)
test.eq(1, first_via(&h).*)
test.eq(1, first_again(&h).*)
test.eq(1, first_kept(&h).*)
test.eq(1, first_ref(h).*)
test.eq(3, same(&h).n)

-- After the last use of the kept borrow, the target can change through another name.
r := first_of(&h)
r.* = 10
test.eq(10, h.xs[0])
h2.xs = {7}
test.eq({7}, h.xs)

-- A borrow of the target kept in a struct local, an optional local or a loop capture can be returned (N-16).
type B:
    p &int

fn (scope &H) opt() -> scope ?&int:
    return &self.xs[0]

fn first_field(scope hr &^H) -> scope &int:
    b := B{p: &hr.n}
    b.p = &hr.xs[0]
    return b.p

fn first_opt(scope hr &^H) -> scope &int:
    o := hr.opt()
    return o.?

fn first_loop(scope hr &^H) -> scope &int:
    for hr.xs |&x|:
        y := x
        return y
    return &hr.n

fn (scope &H) first_loop2() -> scope &int:
    for self.xs |&x|:
        return x
    return &self.n

test.eq(7, first_field(&h).*)
test.eq(7, first_opt(&h).*)
test.eq(7, first_loop(&h).*)
test.eq(7, h.first_loop2().*)

-- A borrow that a method of a trait object returns can be used in the same expression.
type Fst trait:
    fn fst() -> scope &int
    fn sel(scope x &int) -> scope &int

type H3:
    with Fst
    xs []int

fn (scope &H3) fst() -> scope &int:
    return &self.xs[0]

fn (&H3) sel(scope x &int) -> scope &int:
    return x

fn viadyn(d ^Dyn[Fst]) -> int:
    return d.fst().* + d.fst().*

test.eq(8, viadyn(^H3{xs: {4}}))

-- A method whose result borrows another argument keeps only that argument.
fn viasel(d ^Dyn[Fst]) -> int:
    k := 5
    q := d.sel(&k)
    return q.*

test.eq(5, viasel(^H3{xs: {4}}))

--cytest: pass
