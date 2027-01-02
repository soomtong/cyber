-- A span taken through a local borrow of a slice of plain data in an element of a list (`s := q.*.span()` of `q :=
-- &o.*[1]`) marks the buffer of the slice (N-239 review).
fn show(o &[][]int, p &&[]int, k int):
    q := &o.*[1]
    s := q.*.span()
    p.* = {}
    junk := []int{99}
    print(s[1])

fn main():
    xs := [][]int{{1, 5}, {2, 6}}
    ys := xs
    show(&ys, &&xs[1], 0)

--cytest: panic
--panic: Cannot change `the elements of a list` while a local borrows `q.*.span()`, which shares its memory, because the borrow would point to freed memory. Change it after the last use of that local.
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
--@MainPath():6:5 show:
--    p.* = {}
--    ^
--@MainPath():13:5 main:
--    show(&ys, &&xs[1], 0)
--    ^
--@MainPath(): main
