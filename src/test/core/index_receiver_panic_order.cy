-- The receiver `ps[i]` is lent to the method and found when the call runs, before its argument `xs[j]` is read. The
-- borrow mark of the receiver comes after the argument, and does not move the argument before the receiver.
type P:
    v int
    s str
fn (&P) setv(a int):
    self.v = a
fn t(ps []P, xs []int, i int, j int):
    ps[i].setv(xs[j])
t({P{v: 1, s: 'a'}}, {1}, 8, 9)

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
--@MainPath():9:5 t:
--    ps[i].setv(xs[j])
--    ^
--@MainPath():10:1 main:
--t({P{v: 1, s: 'a'}}, {1}, 8, 9)
--^
