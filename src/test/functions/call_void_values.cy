use test

-- `void` values in functions that run their own code (with `-Dmir -Dno-inline` the code generated through the MIR,
-- `src/mir_bc.zig`): a `void` local, a call whose `void` result is kept, `Ptr[void]` reads, `?void`, and generic
-- code instantiated with `void`.

global Count int = 0

fn tick() -> void:
    Count += 1

fn ticks(n int) -> int:
    v := tick()
    var w void = tick()
    w = tick()
    _ = v
    return Count + n

fn keep(x %T) -> T:
    Count += 10
    return x

fn read(p Ptr[%T]) -> T:
    Count += 100
    return p.*

fn opt(x %T) -> ?T:
    return x

fn res(x %T) -> !T:
    return x

fn generic_void() -> int:
    v := keep(tick())
    keep(v)
    u := read(as[Ptr[void]] 8)
    _ = u
    o := opt(tick())
    if o != none:
        Count += 1000
    o.?
    r := res(tick())
    r !else panic('no')
    return Count

fn make_void() -> void:
    return tick()

fn ret_void() -> int:
    make_void()
    return Count

Count = 0
test.eq(ticks(5), 8)
Count = 0
test.eq(generic_void(), 1123)
Count = 0
test.eq(ret_void(), 1)
--cytest: pass
