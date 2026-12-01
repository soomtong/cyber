use test

-- `p.*` reads the value of an exclusive borrow `&&T`, and `p.* += 1` changes it.
fn bump(p &&int):
    p.* += 1

fn get(p &&int) -> int:
    return p.*

k := 1
bump(&&k)
test.eq(2, get(&&k))

--cytest: pass
