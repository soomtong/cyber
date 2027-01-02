-- A loop over a span of an element of a vector of borrows (`for v[1].span() |x|`) marks the list during the loop
-- (N-372). It read freed memory.
fn show(o &[][]int, p &&[]int):
    v := [2]&[]int{&o.*[0], &o.*[1]}
    for v[1].span() |x|:
        p.* = {}
        junk := []int{99}
        print(x)
fn main():
    xs := [][]int{{1, 5}, {2, 6}}
    ys := xs
    show(&ys, &&xs[1])

--cytest: panic
--panic: Cannot change `the elements of a list` while a call or a loop up the stack borrows `v[1].span()`, which shares its memory, because the borrow would point to freed memory. Change it after that call or loop ends.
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
--@MainPath():6:9 show:
--        p.* = {}
--        ^
--@MainPath():12:5 main:
--    show(&ys, &&xs[1])
--    ^
--@MainPath(): main
