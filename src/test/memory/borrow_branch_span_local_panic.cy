-- A local keeps the span that a branch gives from a list at a computed index as it is. A borrow through the local in a
-- later statement marks the buffer, so changing the element through a copy panics (N-329).
type It:
    ns []int
fn mk(n int) -> It:
    return It{ns: {n, n + 1}}
fn main():
    rows := [][]It{{mk(1)}, {mk(2)}}
    xs := rows
    dflt := []It{mk(9)}
    i := 1
    sp := if (i > 0) rows[i - 1].span() else dflt.span()
    print(sp[0].ns[0])
    v := &sp[0].ns[0]
    xs[0][0] = mk(100)
    print(v.*)

--cytest: panic
--panic: Cannot change `xs[0][0]` while a local borrows `sp[0].ns[0]`, which shares its memory, because the borrow would point to freed memory. Change it after the last use of that local.
--
--[trace]
--@MainPath():15:5 main:
--    xs[0][0] = mk(100)
--    ^
--@MainPath(): main
