-- A parameter whose borrow field the body rebinds (`b.q = &o.*[1]`) is a local borrow for the marks (N-371): a local
-- that keeps `first(b.q)` marks the list.
type B:
    q &[]int
fn first(scope o &[]int) -> scope &int:
    return &o.*[0]
fn show(b B, o &[][]int, p &&[]int):
    b.q = &o.*[1]
    r := first(b.q)
    p.* = {}
    junk := []int{99}
    print(r.*)
fn main():
    xs := [][]int{{1, 5}, {2, 6}}
    ys := xs
    z := []int{7}
    show(B{q: &z}, &ys, &&xs[1])

--cytest: panic
--panic: Cannot change `the elements of a list` while a local borrows `first(b.q)`, which shares its memory, because the borrow would point to freed memory. Change it after the last use of that local.
--
--[trace]
--core:2092:9 check_free:
--        @borrow_check(@unsafeCast(int, buf), 0, '\x02the elements of a list')
--        ^
--core:1820:9 Slice.@deinit:
--        check_free(@unsafeCast(Ptr[RawBuffer[byte]], self.buf))
--        ^
--core:5661:9 @destruct[[]int]:
--        val.@deinit()
--        ^
--@MainPath():10:5 show:
--    p.* = {}
--    ^
--@MainPath():17:5 main:
--    show(B{q: &z}, &ys, &&xs[1])
--    ^
--@MainPath(): main
