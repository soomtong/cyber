-- A builtin index changes nothing and does not count as a call for the order of evaluation, but it can panic. The
-- place of an assignment is still found after the value, so the index of the value panics first.
type P:
    v int
    s str
fn t(ps []P, xs []int, ss []str, i int, j int):
    ps[i].v = xs[j]
    print(ps[i].v)
ps := {P{v: 1, s: 'a'}, P{v: 2, s: 'b'}}
t(ps, {1, 2, 3}, {'x', 'y', 'z'}, 5, 7)

--cytest: panic
--panic: The index 7 is out of bounds.
--
--[trace]
--core:217:5 panic_oob:
--    panic('The index %{x} is out of bounds.')
--    ^
--core:1725:9 Slice.@index_addr:
--        panic_oob(idx)
--        ^
--@MainPath():7:15 t:
--    ps[i].v = xs[j]
--              ^
--@MainPath():10:1 main:
--t(ps, {1, 2, 3}, {'x', 'y', 'z'}, 5, 7)
--^
