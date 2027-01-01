-- A loop by value over a span whose list the statement cannot find again (a computed index, a branch, a trait
-- method) marks the buffer that the span points into, so replacing the list through a copy in the body panics (N-327).
type It:
    ns []int
fn mk(n int) -> It:
    return It{ns: {n, n + 1}}
fn main():
    ws := [][]It{{mk(1), mk(20)}}
    us := ws
    k := 0
    for us[k + 0].span() |it|:
        print(it.ns[0])
        ws[0] = {mk(9)}

--cytest: panic
--panic: Cannot change `the elements of a list` while a call or a loop up the stack borrows `us[k + 0].span()`, which shares its memory, because the borrow would point to freed memory. Change it after that call or loop ends.
--
--[trace]
--@MainPath():13:9 main:
--        ws[0] = {mk(9)}
--        ^
--@MainPath(): main
