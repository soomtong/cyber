-- A span of an element of a vector of borrows read through a borrow of the vector (`w[1].span()` of `w := &v`) marks
-- the list (N-372). It read freed memory.
fn show(o &[][]int, p &&[]int):
    v := [2]&[]int{&o.*[0], &o.*[1]}
    w := &v
    s := w[1].span()
    p.* = {}
    junk := []int{99}
    print(s[0])
fn main():
    xs := [][]int{{1, 5}, {2, 6}}
    ys := xs
    show(&ys, &&xs[1])

--cytest: panic
--panic: Cannot change `the elements of a list` while a local borrows `w[1].span()`, which shares its memory, because the borrow would point to freed memory. Change it after the last use of that local.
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
--@MainPath():7:5 show:
--    p.* = {}
--    ^
--@MainPath():13:5 main:
--    show(&ys, &&xs[1])
--    ^
--@MainPath(): main
