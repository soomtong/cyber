use test
use c

-- A C struct literal that leaves out a function pointer field zeroes it (`mir_lower.constant`). Nothing is called:
-- the wasm32 build has no FFI, where `on_a` is zero too.

type Hooks cstruct:
    id int
    on_a #[extern] fn(int) -> int
    on_b #[extern] fn() -> void

#[extern]
fn twice(x int) -> int:
    return x * 2

h := Hooks{id: 3, on_a: twice}
test.eq(h.id, 3)
test.eq(as[int] h.on_b, 0)

--cytest: pass
