use test

-- A borrow of a place behind a reference that a local keeps is recorded until no local borrows its owner. After the
-- last use, the place can change through another name.
type H:
    xs []int
    next ?^H

type W:
    p &int

fn first(scope xs &[]int) -> scope &int:
    return &xs[0]

a := ^Array[int]{1, 2, 3}
b := a

r := &a.*[0]
test.eq(1, r.*)
b.* << 4

-- A copy keeps the record until its own last use.
r1 := &a.*[1]
r2 := r1
test.eq(2, r1.*)
test.eq(2, r2.*)
b.* << 5

-- A struct that holds the borrow.
w := W{p: &a.*[2]}
test.eq(3, w.p.*)
b.* << 6

-- A local of a loop body ends with each pass.
for 0..3 |i|:
    e := &a.*[i]
    test.eq(i + 1, e.*)
    b.* << i
test.eq(9, a.*.len())

-- The borrow that a `scope` call returns.
h := ^H{xs: {7, 8}, next: none}
h2 := h
f := first(&h.xs)
test.eq(7, f.*)
h2.xs = {9}

-- Behind an option of a reference, the local keeps the target alive.
h.next = ^H{xs: {10}, next: none}
g := &h.next.?.xs[0]
test.eq(10, g.*)
h2.next = none

fn take(n ^H, m ^H) -> int:
    q := &n.xs[0]
    v := q.*
    m.xs = {1}
    return v
test.eq(9, take(h, h2))
test.eq({1}, h.xs)

-- A `scope` call on a place behind a reference field.
type Box:
    h ^H
fn (&Box) head() -> int:
    q := first(&self.h.xs)
    return q.*
test.eq(1, Box{h: h}.head())

-- Behind an option that is not a reference.
type I:
    xs []int
type J:
    inner ?I
j := ^J{inner: I{xs: {1, 2}}}
ji := &j.inner.?.xs[0]
test.eq(1, ji.*)

-- A borrow through a captured reference ends after its last use.
f2 := fn() -> int:
    q := &h.xs[0]
    v := q.*
    h.xs << v
    return h.xs.len()
test.eq(2, f2())

-- A borrow passed to a call that does not return it is not kept by the `if` expression.
fn val(p &int) -> int:
    return p.*
y1 := 5
y2 := 6
rv := if (val(&h.xs[0]) == 1) &y1 else &y2
h2.xs << 1
test.eq(5, rv.*)

-- An outer local can take a borrow whose mark is in its own block.
c := 1
w2 := W{p: &a.*[0]}
var o &int = &a.*[1]
if c == 1:
    e2 := &a.*[2]
    test.eq(3, e2.*)
    o = w2.p
test.eq(1, o.*)

--cytest: pass
