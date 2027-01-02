-- A field read out of such a branch value as an argument (`usr((if (c) W{r: &q.*[0]} else ...).r, p)`) marks the list
-- during the call (N-372). It read freed memory.
type W:
    r &int
fn usr(r &int, p &&[]int):
    p.* = {}
    junk := []int{99}
    print(r.*)
fn show(o &[][]int, p &&[]int):
    q := &o.*[1]
    usr((if (p.*.len() > 0) W{r: &q.*[0]} else W{r: &q.*[1]}).r, p)
fn main():
    xs := [][]int{{1, 5}, {2, 6}}
    ys := xs
    show(&ys, &&xs[1])

--cytest: panic
--panic: Cannot change `the elements of a list` while a call or a loop up the stack borrows `(if (p.*.len() > 0) W{r: &q.*[0]} else W{r: &q.*[1]}).r`, which shares its memory, because the borrow would point to freed memory. Change it after that call or loop ends.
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
--@MainPath():6:5 usr:
--    p.* = {}
--    ^
--@MainPath():11:5 show:
--    usr((if (p.*.len() > 0) W{r: &q.*[0]} else W{r: &q.*[1]}).r, p)
--    ^
--@MainPath():15:5 main:
--    show(&ys, &&xs[1])
--    ^
--@MainPath(): main
