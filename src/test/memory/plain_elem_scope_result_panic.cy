-- A borrow that a `scope` call returns from a slice of plain data in an element of a list (`first(&o.*[1])`) marks
-- the buffer of that slice (N-239 review).
fn first(scope xs &[]int) -> scope &int:
    return &xs.*[0]

fn show(o &[][]int, p &&[]int, k int):
    r := first(&o.*[1])
    p.* = {}
    junk := []int{99}
    print(r.*)

fn main():
    xs := [][]int{{1, 5}, {2, 6}}
    ys := xs
    show(&ys, &&xs[1], 0)

--cytest: panic
--panic: Cannot change `the elements of a list` while a local borrows `o.*[1]`, which shares its memory, because the borrow would point to freed memory. Change it after the last use of that local.
--
--[trace]
--core:2091:9 check_free:
--        @borrow_check(@unsafeCast(int, buf), 0, '\x02the elements of a list')
--        ^
--core:1820:9 Slice.@deinit:
--        check_free(@unsafeCast(Ptr[RawBuffer[byte]], self.buf))
--        ^
--core:5652:9 @destruct[[]int]:
--        val.@deinit()
--        ^
--@MainPath():8:5 show:
--    p.* = {}
--    ^
--@MainPath():15:5 main:
--    show(&ys, &&xs[1], 0)
--    ^
--@MainPath(): main
