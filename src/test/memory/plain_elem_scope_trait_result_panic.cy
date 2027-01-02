-- A local that keeps what a method of a trait object returns from the outer list its `scope` parameter is lent (`r
-- := d.first(o)`) marks the target of the borrow (N-239 security review).
type Pk trait:
    fn first(scope o &[][]int) -> scope &int
type P:
    with Pk
    n int
fn (&P) first(scope o &[][]int) -> scope &int:
    return &o.*[1][0]
fn show(d ^Dyn[Pk], o &[][]int, p &&[]int):
    r := d.first(o)
    p.* = {}
    junk := []int{99}
    print(r.*)
fn main():
    xs := [][]int{{1, 5}, {2, 6}}
    ys := xs
    show(^P{n: 1}, &ys, &&xs[1])

--cytest: panic
--panic: Cannot change `the elements of a list` while a local borrows `d.first(o)`, which shares its memory, because the borrow would point to freed memory. Change it after the last use of that local.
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
--@MainPath():12:5 show:
--    p.* = {}
--    ^
--@MainPath():18:5 main:
--    show(^P{n: 1}, &ys, &&xs[1])
--    ^
--@MainPath(): main
