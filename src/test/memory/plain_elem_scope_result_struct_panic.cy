-- A value that keeps what a `scope` function returns from the outer list it is lent in a field (`w := W{p:
-- first(o)}`) marks what the borrow in the field points to (N-239 review).
fn first(scope o &[][]int) -> scope &int:
    return &o.*[1][0]
type W:
    p &int
fn show(o &[][]int, p &&[]int, k int):
    w := W{p: first(o)}
    p.* = {}
    junk := []int{99}
    print(w.p.*)

fn main():
    xs := [][]int{{1, 5}, {2, 6}}
    ys := xs
    show(&ys, &&xs[1], 0)


--cytest: panic
--panic: Cannot change `the elements of a list` while a local borrows `{p: first(o)}`, which shares its memory, because the borrow would point to freed memory. Change it after the last use of that local.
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
--@MainPath():9:5 show:
--    p.* = {}
--    ^
--@MainPath():16:5 main:
--    show(&ys, &&xs[1], 0)
--    ^
--@MainPath(): main
