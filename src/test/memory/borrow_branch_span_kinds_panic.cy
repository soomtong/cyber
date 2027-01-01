-- A span that a branch gives from a method (`hh.items()`), through a borrow of a list (`r.span()`) or from a local span
-- (`sp`) marks the list it points into, so changing an element through a copy panics while a local keeps a borrow of
-- it (N-328).
type It:
    ns []int
type H:
    xs []It
fn mk(n int) -> It:
    return It{ns: {n, n + 1}}
fn (scope &H) items() -> scope [&]It:
    return self.xs.span()
fn main():
    hh := H{xs: {mk(1)}}
    h3 := H{xs: {mk(3)}}
    ys := [][]It{{mk(5)}}
    xs := ys
    r := &ys[0]
    sp := h3.xs.span()
    k := 0
    a := &(if (k == 0) hh.items() else h3.items())[0].ns[0]
    b := &(if (k == 0) r.span() else sp)[0].ns[0]
    print(a.* + b.*)
    h2 := hh
    h2.xs[0] = mk(100)
    print(a.*)

--cytest: panic
--panic: Cannot change `h2.xs[0]` while a local borrows `(if (k == 0) hh.items() else h3.items())[0].ns[0]`, which shares its memory, because the borrow would point to freed memory. Change it after the last use of that local.
--
--[trace]
--@MainPath():24:5 main:
--    h2.xs[0] = mk(100)
--    ^
--@MainPath(): main
