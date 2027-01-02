-- A loop over a plain list inside a list element (`for o.*[1] |x|`) marks its buffer, so releasing it in the body
-- through a borrow of the list panics (N-239).
fn show(o &[][]int, p &&[]int):
    for o.*[1] |x|:
        p.* = {}
        print(x)

fn main():
    xs := [][]int{{1, 5}, {2, 6}}
    ys := xs
    show(&ys, &&xs[1])

--cytest: panic
--panic: Cannot change `the elements of a list` while a call or a loop up the stack borrows `o.*[1]`, which shares its memory, because the borrow would point to freed memory. Change it after that call or loop ends.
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
--@MainPath():11:5 main:
--    show(&ys, &&xs[1])
--    ^
--@MainPath(): main
