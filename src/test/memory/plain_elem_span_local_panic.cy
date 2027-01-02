-- A local span of a slice of plain data in an element of a list (`s := o.*[1].span()`) marks its buffer, which a
-- borrow of the same slice then releases (N-239 review).
fn show(o &[][]int, p &&[]int, k int):
    s := o.*[1].span()
    p.* = {}
    junk := []int{99}
    print(s[1])
    print(junk.len())

fn main():
    xs := [][]int{{1, 5}, {2, 6}}
    ys := xs
    show(&ys, &&xs[1], 0)

--cytest: panic
--panic: Cannot change `the elements of a list` while a local borrows `o.*[1]`, which shares its memory, because the borrow would point to freed memory. Change it after the last use of that local.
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
--@MainPath():5:5 show:
--    p.* = {}
--    ^
--@MainPath():13:5 main:
--    show(&ys, &&xs[1], 0)
--    ^
--@MainPath(): main
