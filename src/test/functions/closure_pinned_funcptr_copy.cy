use t 'test'

-- A closure that captures a borrow (pinned) and a function pointer local frees the box of the pointer's copy (N-83).
-- It leaked 'funcptr_t'.
fn calls() -> int:
    total := 3
    t := &total
    plain := fn(a int) -> int => a * 2
    h := fn() -> int => plain(4) + t.*
    return h()

fn many() -> int:
    total := 3
    t := &total
    plain := fn(a int) -> int => a * 2
    s := 0
    for 0..100 |i|:
        h := fn() -> int => plain(i) + t.*
        s += h()
    return s

t.eq(calls(), 11)
t.eq(many(), 10200)

--cytest: pass
