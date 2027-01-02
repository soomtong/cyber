-- A loop over a span of a slice of plain data in an element of a list, at an index that cannot be read again (`for
-- o.*[k + 1].span() |x|`), marks the buffer through the hidden local of the loop (N-239 review).
fn show(o &[][]int, p &&[]int, k int):
    for o.*[k + 1].span() |x|:
        p.* = {}
        junk := []int{99}
        print(x)

fn main():
    xs := [][]int{{1, 5}, {2, 6}}
    ys := xs
    show(&ys, &&xs[1], 0)

--cytest: panic
--panic: Cannot change `the elements of a list` while a call or a loop up the stack borrows `o.*[k + 1].span()`, which shares its memory, because the borrow would point to freed memory. Change it after that call or loop ends.
--
--[trace]
--core:2088:9 check_free:
--        @borrow_check(@unsafeCast(int, buf), 0, '\x02the elements of a list')
--        ^
--core:1818:9 Slice.@deinit:
--        check_free(@unsafeCast(Ptr[RawBuffer[byte]], self.buf))
--        ^
--core:5650:9 @destruct[[]int]:
--        val.@deinit()
--        ^
--@MainPath():5:9 show:
--        p.* = {}
--        ^
--@MainPath():12:5 main:
--    show(&ys, &&xs[1], 0)
--    ^
--@MainPath(): main
