-- A branch argument that borrows an element of a list of plain data behind a borrow that a local holds (`if (c)
-- &q.*[0] else &q.*[1]` of `q := &o.*[1]`) marks that list during the call (N-372). It read freed memory.
fn usr(r &int, p &&[]int):
    p.* = {}
    junk := []int{99}
    print(r.*)
fn show(o &[][]int, p &&[]int):
    q := &o.*[1]
    usr(if (p.*.len() > 0) &q.*[0] else &q.*[1], p)
fn main():
    xs := [][]int{{1, 5}, {2, 6}}
    ys := xs
    show(&ys, &&xs[1])

--cytest: panic
--panic: Cannot change `the elements of a list` while a call or a loop up the stack borrows `if (p.*.len() > 0) &q.*[0] else &q.*[1]`, which shares its memory, because the borrow would point to freed memory. Change it after that call or loop ends.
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
--@MainPath():4:5 usr:
--    p.* = {}
--    ^
--@MainPath():9:5 show:
--    usr(if (p.*.len() > 0) &q.*[0] else &q.*[1], p)
--    ^
--@MainPath():13:5 main:
--    show(&ys, &&xs[1])
--    ^
--@MainPath(): main
