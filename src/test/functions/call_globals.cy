use test

-- Globals in functions that run their own code (with `-Dmir -Dno-inline` the code generated through the MIR,
-- `src/mir_bc.zig`): reads, writes, fields, `&G`, a managed global, and the order of a global's read around a call
-- that changes it.

type S:
    x int
    y int

global G int = 1
global H S = S{x=1, y=2}
global Name str = 'a'
global Box ?^S = none
global Ptr_h Ptr[S] = none

fn bump() -> int:
    G += 10
    H.x += 100
    return 1

-- The global is read before the call on its right changes it.
fn sum_g() -> int:
    return G + bump()

fn sum_h() -> int:
    return H.x + bump()

fn args(a int, b int) -> int:
    return a * 1000 + b

fn arg_order() -> int:
    return args(G, bump())

fn setter(n int) -> void:
    G = n * 2
    H.y = n
    H = S{x=H.y, y=H.x}

fn names() -> str:
    Name = Name + 'b'
    return Name

fn boxed() -> int:
    Box = ^S{x=5, y=6}
    if Box |b|:
        return b.x + b.y
    return 0

fn addr() -> int:
    p := &G
    p.* = 42
    return G

fn through_ptr() -> int:
    Ptr_h = as[Ptr[S]] &H
    Ptr_h.y = 7
    return Ptr_h.x + H.y

test.eq(sum_g(), 2)
test.eq(sum_h(), 102)
test.eq(arg_order(), 21001)
setter(3)
test.eq(G, 6)
test.eq(H.x, 3)
test.eq(H.y, 301)
test.eq(names(), 'ab')
test.eq(names(), 'abb')
test.eq(boxed(), 11)
test.eq(addr(), 42)
test.eq(through_ptr(), 10)

--cytest: pass
