-- A lent receiver `ps[i]` and two indexed arguments: the indexes panic in the order of the source, the receiver
-- first, as with one argument.
type P:
    v int
    s str
fn (&P) nm(a int, b int) -> str:
    return '%{self.v}%{a}%{b}'
fn t(ps []P, xs []int, ys []int, i int, j int):
    print(ps[i].nm(xs[j], ys[j]))
t({P{v: 1, s: 'a'}}, {1, 0, 2}, {1, 2, 3}, 8, 9)

--cytest: panic
--panic: The index 8 is out of bounds.
--
--[trace]
--core:217:5 panic_oob:
--    panic('The index %{x} is out of bounds.')
--    ^
--core:1725:9 Slice.@index_addr:
--        panic_oob(idx)
--        ^
--@MainPath():9:11 t:
--    print(ps[i].nm(xs[j], ys[j]))
--          ^
--@MainPath():10:1 main:
--t({P{v: 1, s: 'a'}}, {1, 0, 2}, {1, 2, 3}, 8, 9)
--^
