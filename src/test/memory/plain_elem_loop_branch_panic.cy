-- A loop over a branch expression that gives a span of an inner list (`for (if (k == 0) o.*[1].span() else
-- o.*[0].span()) |x|`) marks the span of the branch that ran (N-239 review).
fn show(o &[][]int, p &&[]int, k int):
    for (if (k == 0) o.*[1].span() else o.*[0].span()) |x|:
        p.* = {}
        junk := []int{99}
        print(x)

fn main():
    xs := [][]int{{1, 5}, {2, 6}}
    ys := xs
    show(&ys, &&xs[1], 0)

--cytest: panic
--panic: Cannot change `the elements of a list` while a call or a loop up the stack borrows `(if (k == 0) o.*[1].span() else o.*[0].span())`, which shares its memory, because the borrow would point to freed memory. Change it after that call or loop ends.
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
--@MainPath():5:9 show:
--        p.* = {}
--        ^
--@MainPath():12:5 main:
--    show(&ys, &&xs[1], 0)
--    ^
--@MainPath(): main
