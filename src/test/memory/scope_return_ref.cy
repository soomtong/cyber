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
    return It{w=self, cur=self.h}

-- A copy of the `scope` parameter points where the parameter does.
fn first_copy(scope hr &^H) -> scope &int:
    hr2 := hr
    return &hr2.xs[0]

h := ^H{xs={1, 2}, n=3}
w := W{h=h}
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

--cytest: pass
