-- The left operand indexes a list, and the right one adds a statement (a struct copied out of a span). The left
-- index is evaluated before that statement, so its panic comes first.
type P:
    v int
    s str
fn t(xs []int, cs [&const]P, i int, j int):
    print(xs[i] == cs[j].v)
ps := {P{v: 1, s: 'a'}}
t({1, 2}, ps.span().const_span(), 5, 7)

--cytest: panic
--panic: The index 5 is out of bounds.
--
--[trace]
--core:217:5 panic_oob:
--    panic('The index %{x} is out of bounds.')
--    ^
--core:1725:9 Slice.@index_addr:
--        panic_oob(idx)
--        ^
--@MainPath():7:11 t:
--    print(xs[i] == cs[j].v)
--          ^
--@MainPath():9:1 main:
--t({1, 2}, ps.span().const_span(), 5, 7)
--^
