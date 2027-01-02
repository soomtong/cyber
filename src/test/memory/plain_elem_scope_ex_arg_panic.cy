-- An exclusive borrow that a `scope` call returns out of an inner list (`usrx(firstx(o), p)`, `-> scope &&int`) is
-- marked during the call like a shared one, when another argument can free the list (N-372, rev384). It read freed
-- memory.
fn firstx(scope o &&[][]int) -> scope &&int:
    return &&o.*[1][0]
fn usrx(r &&int, p &&[]int):
    p.* = {}
    junk := []int{99}
    print(r.*)
fn show(o &&[][]int, p &&[]int, k int):
    usrx(firstx(o), p)
fn main():
    xs := [][]int{{1, 5}, {2, 6}}
    ys := xs
    show(&&ys, &&xs[1], 1)

--cytest: panic
--panic: Cannot change `the elements of a list` while a call or a loop up the stack borrows `firstx(o)`, which shares its memory, because the borrow would point to freed memory. Change it after that call or loop ends.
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
--@MainPath():7:5 usrx:
--    p.* = {}
--    ^
--@MainPath():11:5 show:
--    usrx(firstx(o), p)
--    ^
--@MainPath():15:5 main:
--    show(&&ys, &&xs[1], 1)
--    ^
--@MainPath(): main
