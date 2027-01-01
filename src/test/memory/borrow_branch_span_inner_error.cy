-- A span in a branch of the elements of an inner list that a `scope` call returns (`spi(&ys)` is `a[0].span()`), or
-- of a list at a computed index, cannot be marked after the statement (N-323).
type It:
    ns []int
fn mk(n int) -> It:
    return It{ns: {n, n + 1}}
fn spi(scope a &[][]It) -> scope [&]It:
    return a[0].span()
fn main():
    ys := [][]It{{mk(1)}}
    zs := [][]It{{mk(7)}}
    k := 0
    v := &(if (k == 0) spi(&ys) else spi(&zs))[0].ns[0]
    print(v.*)

--cytest: error
--CompileError: `spi(&ys)` borrows into the elements of a list in a branch that cannot be found again after the statement (a computed index or a call), so the borrow cannot be checked while a local keeps it. Compute the index or the list in a statement before this one.
--
--@MainPath():13:24:
--    v := &(if (k == 0) spi(&ys) else spi(&zs))[0].ns[0]
--                       ^~~~~~~~
--
