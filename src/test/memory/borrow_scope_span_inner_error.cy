-- The elements of a span that a `scope` call returns are found again only when they are those of a list that the call
-- borrows (`a.span()`). A span of an inner list (`a[0].span()`) or a list in the span cannot be, so a local cannot
-- keep a borrow of their elements (N-323).
type It:
    ns []int
fn mk(n int) -> It:
    return It{ns: {n, n + 1}}
fn spi(scope a &[][]It) -> scope [&]It:
    return a[0].span()
fn main():
    xs := [][]It{{mk(1)}, {mk(50)}}
    ys := xs
    v := &spi(&ys)[0].ns[0]
    print(v.*)

--cytest: error
--CompileError: `spi(&ys)[0].ns[0]` borrows into the elements of a list that cannot be found again after the statement, so the borrow cannot be checked while a local keeps it. Keep the list in a local first.
--
--@MainPath():13:10:
--    v := &spi(&ys)[0].ns[0]
--         ^~~~~~~~~~~~~~~~~~
--
