-- A loop over what a `scope` function of the program returns (`for first(&o.*[1]) |x|`) marks the elements through
-- the hidden local of the loop, since the result can be in an inner list (N-239 review).
fn first(scope xs &[]int) -> scope [&]int:
    return xs.span()
fn show(o &[][]int, p &&[]int, k int):
    for first(&o.*[1]) |x|:
        p.* = {}
        junk := []int{99}
        print(x)

fn main():
    xs := [][]int{{1, 5}, {2, 6}}
    ys := xs
    show(&ys, &&xs[1], 0)

--cytest: panic
--panic: Cannot change `the elements of a list` while a call or a loop up the stack borrows `first(&o.*[1])`, which shares its memory, because the borrow would point to freed memory. Change it after that call or loop ends.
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
--@MainPath():7:9 show:
--        p.* = {}
--        ^
--@MainPath():14:5 main:
--    show(&ys, &&xs[1], 0)
--    ^
--@MainPath(): main
