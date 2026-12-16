-- Pre-existing (both paths): a pinned closure (it captures a borrow, or another closure value) that also keeps
-- a copy of a function pointer local leaks the `^fn` box of the copy.
fn calls() -> int:
    total := 3
    t := &total
    plain := fn(a int) -> int => a * 2
    h := fn() -> int => plain(4) + t.*
    return h()

print(calls())
