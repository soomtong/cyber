use test

-- A large place read before a later operand that runs code is copied to keep its value (`project_eval_order.md`).
-- The copy takes the argument's slot, so these frames stay as small as the removed tree generator's: each would be over
-- the limit of 65535 registers if the copies took space of their own.

type Big:
    pad [8000]int
    x int

type Wrap:
    b Big
    x int

type Outer:
    w Wrap
    y int

type Res:
    id int

global dropped int = 0

fn (&Res) @deinit():
    dropped += 1

type BigR:
    pad [8000]int
    r ^Res
    x int

fn usebig(b Big) -> int:
    return b.x

fn one() -> int:
    return 1

fn mk(x int) -> Big:
    return Big{pad: undef, x: x}

fn idb(b Big) -> Big:
    return b

fn f3(a Big, b Big, c Big, e int) -> int:
    return usebig(a) + usebig(b) * 10 + usebig(c) * 100 + e * 1000

fn f4(a Big, b Big, c Big, d Big, e int) -> int:
    return usebig(a) + usebig(b) * 10 + usebig(c) * 100 + usebig(d) * 1000 + e * 10000

-- One place for several arguments.
fn same(b Big) -> int:
    return f4(b, b, b, b, one())

test.eq(same(mk(1)), 11111)

-- The place is used after the call, and the last operand is computed from a call.
fn after() -> int:
    b := mk(1)
    r := f3(b, b, b, one() + 1)
    return r + usebig(b)

test.eq(after(), 2112)

-- A nested call that returns a large value, and calls in a loop.
fn nested(b Big, c Big, d Big) -> int:
    return f3(b, idb(c), d, one())

test.eq(nested(mk(1), mk(2), mk(3)), 1321)

fn looped(b Big, c Big) -> int:
    s := 0
    for 0..3 |i|:
        s += f3(b, c, b, one() + i)
    return s

test.eq(looped(mk(1), mk(2)), 6363)

-- The later operand changes the place: the copy keeps the value from before.
fn set(p &Big, v int) -> int:
    p.x = v
    return v

fn two(a Big, b Big, v int) -> int:
    return a.x * 100 + b.x * 10 + v

fn order() -> int:
    x := mk(1)
    r := two(x, x, set(&x, 7))
    return r * 10 + x.x

test.eq(order(), 1177)

-- Struct literals with a large field are made in place, also nested and as arguments.
fn useouter(o Outer, p Outer, q Outer) -> int:
    return o.y + o.w.x + o.w.b.x + p.y + q.w.b.x

fn literals(a Big, b Big, c Big, d Big) -> int:
    w := Outer{w: Wrap{b: a, x: one()}, y: one()}
    return w.y + w.w.b.x + useouter(Outer{w: Wrap{b: a, x: one()}, y: one()}, Outer{w: Wrap{b: b, x: one()}, y: 2},
        Outer{w: Wrap{b: c, x: one()}, y: one()})

test.eq(literals(mk(5), mk(6), mk(7), mk(8)), 22)

-- A struct literal in a loop: the fields made in place do not keep the old value alive along the edge back.
fn useouters(o Outer, p Outer, q Outer) -> int:
    return o.y + p.w.x + q.w.b.x

fn literals_looped(a Big, b Big, c Big) -> int:
    s := 0
    for 0..3 |i|:
        s += useouters(Outer{w: Wrap{b: a, x: one()}, y: i}, Outer{w: Wrap{b: b, x: one()}, y: 0},
            Outer{w: Wrap{b: c, x: one()}, y: 0})
    return s

test.eq(literals_looped(mk(5), mk(6), mk(7)), 27)

-- A local placed in a slot, and a local made later that lives across the call: the call takes the frame above
-- both instead.
fn f5(a Big, b Big, c Big, d Big, e Big, v int) -> int:
    return a.x + b.x * 10 + c.x * 100 + d.x * 1000 + e.x * 10000 + v * 100000

fn late_local(a Big) -> int:
    var t Big = a
    t.x = 1
    k := one()
    u := one() + k
    return f5(a, a, a, t, a, u) + k

test.eq(late_local(mk(3)), 231334)

-- A function with large parameters is called, not inlined, when its parameters would make the frame too large.
fn three(a Big, b Big, c Big) -> int:
    return useouters(Outer{w: Wrap{b: a, x: one()}, y: 1}, Outer{w: Wrap{b: b, x: one()}, y: 0},
        Outer{w: Wrap{b: c, x: one()}, y: 0})

fn calls_three() -> int:
    return three(mk(1), mk(2), mk(3))

test.eq(calls_three(), 5)

-- A large struct literal with padding is not made field by field: the padding stays zero.
type Mixed:
    a byte
    b int

type LargeMixed:
    a byte
    pad [70]int
    m Mixed

fn dirty() -> int:
    var xs [90]int = undef
    for 0..90 |i|:
        xs[i] = -1
    return xs[89]

fn padded(pad [70]int) -> [2]int:
    m := LargeMixed{a: 1, pad: pad, m: Mixed{a: 4, b: 5}}
    p := as[Ptr[int]] &m
    return {p[0], p[71]}

var pad [70]int = undef
_ = dirty()
test.eq(padded(pad), {1, 4})

-- A value with a counted field is copied once (`_seq`). The copies share one `^Res`, released when the last goes.
fn mkr(x int) -> BigR:
    return BigR{pad: undef, r: ^Res{id: x}, x: x}

fn user(a BigR, b BigR, v int) -> int:
    return a.x + b.x + a.r.id + v

fn counted() -> int:
    a := mkr(1)
    r := user(a, a, one())
    return r + a.x

test.eq(counted(), 5)
test.eq(dropped, 1)

--cytest: pass
