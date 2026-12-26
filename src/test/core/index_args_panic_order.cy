-- The `str` argument `ss[k]` is held before the call, so the `int` argument `xs[j]` before it is held too: the panics
-- keep the order of the arguments.
type P:
    v int
    s str
fn (&&P) set2(a int, b str):
    self.v = a
    self.s = b
fn t(ps []P, xs []int, ss []str, i int, j int, k int):
    ps[i].set2(xs[j], ss[k])
t({P{v: 1, s: 'a'}, P{v: 2, s: 'b'}}, {1, 0, 2}, {'x', 'y', 'z'}, 1, 8, 9)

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
--@MainPath():10:16 t:
--    ps[i].set2(xs[j], ss[k])
--               ^
--@MainPath():11:1 main:
--t({P{v: 1, s: 'a'}, P{v: 2, s: 'b'}}, {1, 0, 2}, {'x', 'y', 'z'}, 1, 8, 9)
--^
