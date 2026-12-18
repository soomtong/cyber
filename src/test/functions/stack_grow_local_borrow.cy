use test

-- Borrows of locals held across calls that grow and move the stack: the frame's pointer layout at each call
-- site covers the locals that are live there. In the MIR generator the layout comes from the MIR's storage liveness
-- (`mir_bc.setSiteLayout`).

fn rec(n int) -> int:
    if n == 0: return 0
    return rec(n - 1) + 1

-- A local borrow held across a deep call that grows and moves the stack.
fn hold(n int) -> int:
    x := 40
    p := &x
    r := rec(n)
    return r + p.* + 2

fn bump(p &&int, by int):
    p.* = p.* + by

fn bump_twice(n int) -> int:
    v := n
    bump(&&v, 1)
    bump(&&v, rec(10000))
    return v

fn sw(n int) -> int:
    k := n * 2
    switch k:
        case 0: return 1
        case 2, 4: return rec(5000)
        case 6..10: return 3
        else: return -1

fn deref_chain(p &int, q &int) -> int:
    a := p.* + q.*
    b := rec(10000)
    return a + b + p.*

fn set_through(n int) -> int:
    x := 0
    y := 0
    px := &&x
    px.* = n
    py := &&y
    py.* = rec(n) + px.*
    return x + y

test.eq(hold(20000), 20042)
test.eq(bump_twice(5), 10006)
test.eq(sw(1), 5000)
test.eq(sw(2), 5000)
test.eq(sw(4), 3)
test.eq(sw(9), -1)
test.eq(sw(0), 1)
a := 3
b := 4
test.eq(deref_chain(&a, &b), 10010)
test.eq(set_through(7000), 21000)

--cytest: pass
