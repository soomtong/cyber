-- A shared and an exclusive borrow of elements of one list in one value still mark the list exclusively, so the
-- statement panics rather than let a write through the exclusive borrow free what the other reads (N-320).
type It:
    ns []int
type WX:
    a &int
    b &&It
fn mk(n int) -> It:
    return It{ns: {n, n + 1}}
fn main():
    xs := [][]It{{mk(1), mk(9)}}
    ys := xs
    w := WX{a: &ys[0][0].ns[0], b: &&ys[0][1]}
    print(w.a.*)

--cytest: panic
--panic: Cannot borrow `ys[0][1]` exclusively while a local borrows `ys[0][0].ns[0]`, which shares its memory. Borrow it after the last use of that local.
--
--[trace]
--@MainPath():13:36 main:
--    w := WX{a: &ys[0][0].ns[0], b: &&ys[0][1]}
--                                   ^
--@MainPath(): main
