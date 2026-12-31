-- A local that keeps an element of a list that a branch borrows through a reference marks the lists, also when the
-- marks declare hidden locals that take the IR id of the branch local (N-320).
type It:
    ns []int
fn mk(n int) -> It:
    return It{ns: {n, n + 1}}
fn put(a &&It):
    a.* = mk(100)
fn main():
    xs := [][]It{{mk(1)}, {mk(50)}}
    ys := xs
    r := ^ys
    c := 0
    v := &(if (c == 0) &r[0] else &r[1])[0].ns[0]
    print(v.*)
    put(&&xs[0][0])
    print(v.*)

--cytest: panic
--panic: Cannot change `xs[0][0]` while a local borrows `(if (c == 0) &r[0] else &r[1])[0].ns[0]`, which shares its memory, because the borrow would point to freed memory. Change it after the last use of that local.
--
--[trace]
--@MainPath():16:9 main:
--    put(&&xs[0][0])
--        ^
--@MainPath(): main
