use test

-- Frames near the limit of 65535 registers: each fits as it did in the removed tree generator. Pointer temporaries
-- live across the call (`&global`, the `unwrap_addr` of `o.?`) can share the call's frame, a local whose address
-- is taken keeps the call from taking its slots, and a local that starts after a frame is placed keeps off the
-- slots of the arguments still to come (plan M4c).

type Big:
    pad [8000]int
    x int

fn mk(x int) -> Big:
    return Big{pad: undef, x: x}

fn idb(b Big) -> Big:
    return b

fn one() -> int:
    return 1

fn f4(a Big, b Big, c Big, d Big, v int) -> int:
    return a.x + b.x * 10 + c.x * 100 + d.x * 1000 + v * 10000

fn f5(a Big, b Big, c Big, d Big, e Big, v int) -> int:
    return a.x + b.x * 10 + c.x * 100 + d.x * 1000 + e.x * 10000 + v * 100000

fn g5(a Big, b Big, c Big, d Big, e Big, v int) -> int:
    return a.x + v

global gb Big = mk(3)
global gi int = 2

-- Large globals as arguments: each is read through a pointer temporary.
fn globals() -> int:
    return f5(gb, gb, gb, gb, gb, 1)

test.eq(globals(), 133333)

-- A small callee with large global arguments, also from the main block.
fn small_callee() -> int:
    return g5(gb, gb, gb, gb, gb, 1)

test.eq(small_callee(), 4)
test.eq(g5(gb, gb, gb, gb, gb, 1), 4)

-- A local whose address is taken lives across the call.
fn bump(p Ptr[int]) -> int:
    p.* += 1
    return p.*

fn addressed(a Big) -> int:
    var u Big = a
    u.x = 1
    k := one()
    _ = bump(&k)
    return f5(a, a, a, u, a, 1) + k

test.eq(addressed(mk(3)), 131335)

-- The last operand unwraps an option, or reads a global.
fn unwrapped(a Big, o ?int) -> int:
    return f5(a, a, a, idb(a), a, o.?)

test.eq(unwrapped(mk(3), 2), 233333)

fn global_last(a Big) -> int:
    return f5(a, a, a, idb(a), a, gi)

test.eq(global_last(mk(3)), 233333)

fn options(o ?Big) -> int:
    return f4(o.?, o.?, o.?, o.?, 1)

test.eq(options(mk(1)), 11111)

-- Call results wrapped in options.
fn fo(a ?Big, b ?Big, c ?Big) -> int:
    s := 0
    for 0..2 |i|:
        s += (a ?else mk(0)).x + (b ?else mk(0)).x + (c ?else mk(0)).x + i
    return s

fn wrapped(o Big) -> int:
    return fo(idb(o), idb(o), idb(o))

test.eq(wrapped(mk(1)), 7)

--cytest: pass
