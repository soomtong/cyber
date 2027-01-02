-- As `plain_elem_scope_ex_arg_panic`, from a branch expression (`if (k > 0) firstx(o) else secondx(o)`, N-372). It
-- read freed memory.
fn firstx(scope o &&[][]int) -> scope &&int:
    return &&o.*[1][0]
fn secondx(scope o &&[][]int) -> scope &&int:
    return &&o.*[0][1]
fn usrx(r &&int, p &&[]int):
    p.* = {}
    junk := []int{99}
    print(r.*)
fn show(o &&[][]int, p &&[]int, k int):
    usrx(if (k > 0) firstx(o) else secondx(o), p)
fn main():
    xs := [][]int{{1, 5}, {2, 6}}
    ys := xs
    show(&&ys, &&xs[1], 1)

--cytest: panic
--panic: Cannot change `the elements of a list` while a call or a loop up the stack borrows `if (k > 0) firstx(o) else secondx(o)`, which shares its memory, because the borrow would point to freed memory. Change it after that call or loop ends.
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
--@MainPath():8:5 usrx:
--    p.* = {}
--    ^
--@MainPath():12:5 show:
--    usrx(if (k > 0) firstx(o) else secondx(o), p)
--    ^
--@MainPath():16:5 main:
--    show(&&ys, &&xs[1], 1)
--    ^
--@MainPath(): main
