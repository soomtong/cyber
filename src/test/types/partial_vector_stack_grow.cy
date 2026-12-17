use test

-- A `[..N]&T` holds borrows of locals after its length. A call that grows the stack moves the locals, and the
-- borrows in the elements are patched like those of a `[N]&T`. Before, they still pointed into the freed stack
-- (N-95).

fn deep(n int) -> int:
    if n == 0:
        return 0
    pad := [16]int(0)
    return deep(n - 1) + pad[0]

fn two() -> int:
    x := 40
    y := 1
    pv := [..3]&int{&x, &y}
    _ = deep(2000)
    x += 1
    return pv[0].* + pv[1].*

test.eq(two(), 42)

-- The vector is copied into a slot that is filled later.
fn later() -> int:
    a := 7
    pv := [..2]&int{}
    pv.append(&a)
    _ = deep(2000)
    a = 9
    return pv[0].*

test.eq(later(), 9)
--cytest: pass
