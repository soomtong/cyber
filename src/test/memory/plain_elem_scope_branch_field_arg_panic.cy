-- A field read out of a branch value whose branches hold `scope` results out of an inner list (`(if (k > 0) W{r:
-- first(o)} else W{r: second(o)}).r`) is marked through the value during the call (N-372, rev384). It read freed
-- memory.
fn first(scope o &[][]int) -> scope &int:
    return &o.*[1][0]
fn second(scope o &[][]int) -> scope &int:
    return &o.*[0][1]
fn junkit():
    keep := [][]int{}
    for 0..50 |i|:
        keep << []int{99, 98}
type W:
    r &int
fn usr(r &int, p &&[]int):
    p.* = {}
    junkit()
    print(r.*)
fn show(o &[][]int, p &&[]int, k int):
    usr((if (k > 0) W{r: first(o)} else W{r: second(o)}).r, p)
fn main():
    xs := [][]int{{1, 5}, {2, 6}}
    ys := xs
    show(&ys, &&xs[1], 1)

--cytest: panic
--panic: Cannot change `the elements of a list` while a call or a loop up the stack borrows `(if (k > 0) W{r: first(o)} else W{r: second(o)}).r`, which shares its memory, because the borrow would point to freed memory. Change it after that call or loop ends.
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
--@MainPath():15:5 usr:
--    p.* = {}
--    ^
--@MainPath():19:5 show:
--    usr((if (k > 0) W{r: first(o)} else W{r: second(o)}).r, p)
--    ^
--@MainPath():23:5 main:
--    show(&ys, &&xs[1], 1)
--    ^
--@MainPath(): main
