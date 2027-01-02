-- A local that keeps a literal with a branch value that borrows an element of a list of plain data behind a borrow
-- that a local holds (`W{r: if (c) &q.*[0] else &q.*[1]}`) marks the list while it lives (N-372). It read freed memory.
type W:
    r &int
fn show(o &[][]int, p &&[]int):
    q := &o.*[1]
    w := W{r: if (p.*.len() > 0) &q.*[0] else &q.*[1]}
    p.* = {}
    junk := []int{99}
    print(w.r.*)
fn main():
    xs := [][]int{{1, 5}, {2, 6}}
    ys := xs
    show(&ys, &&xs[1])

--cytest: panic
--panic: Cannot change `the elements of a list` while a local borrows `q.*[0]`, which shares its memory, because the borrow would point to freed memory. Change it after the last use of that local.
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
--@MainPath():8:5 show:
--    p.* = {}
--    ^
--@MainPath():14:5 main:
--    show(&ys, &&xs[1])
--    ^
--@MainPath(): main
