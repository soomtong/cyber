-- A loop over a list that a `scope` call returns marks its buffer through the hidden local of the iterable, so
-- changing an element through a copy while the loop lends it panics (N-324).
type It:
    ns []int
fn mk(n int) -> It:
    return It{ns: {n, n + 1}}
fn put(a &&It):
    a.* = mk(100)
fn firstl(scope a &[][]It) -> scope &[]It:
    return &a[0]
fn main():
    xs := [][]It{{mk(1)}, {mk(50)}}
    ys := xs
    for firstl(&ys) |&it|:
        v := &it.ns[0]
        print(v.*)
        put(&&xs[0][0])
        print(v.*)

--cytest: panic
--panic: Cannot change `xs[0][0]` while a call or a loop up the stack borrows `firstl(&ys)`, which shares its memory, because the borrow would point to freed memory. Change it after that call or loop ends.
--
--[trace]
--@MainPath():17:13 main:
--        put(&&xs[0][0])
--            ^
--@MainPath(): main
