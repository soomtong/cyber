-- A local that keeps an option of a borrow that a `scope` function returns from the outer list it is lent (`r :=
-- find(o, 0)` of `scope ?&int`) marks what the payload points to, only when it holds one (N-239 review).
fn find(scope o &[][]int, k int) -> scope ?&int:
    if k > 5:
        return none
    return &o.*[1][0]

fn show(o &[][]int, p &&[]int):
    r := find(o, 0)
    p.* = {}
    junk := []int{99}
    print(r.?.*)

fn main():
    xs := [][]int{{1, 5}, {2, 6}}
    ys := xs
    show(&ys, &&xs[1])

--cytest: panic
--panic: Cannot change `the elements of a list` while a local borrows `find(o, 0)`, which shares its memory, because the borrow would point to freed memory. Change it after the last use of that local.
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
--    show(&ys, &&xs[1])
--    ^
--@MainPath(): main
