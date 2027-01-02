-- A local that keeps such a branch value (`r := if (c) &q.*[0] else &q.*[1]`) marks the list through the borrow while
-- it lives (N-372). It read freed memory.
fn usr(r &int, p &&[]int):
    p.* = {}
    junk := []int{99}
    print(r.*)
fn show(o &[][]int, p &&[]int):
    q := &o.*[1]
    r := if (p.*.len() > 0) &q.*[0] else &q.*[1]
    usr(r, p)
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
--@MainPath():4:5 usr:
--    p.* = {}
--    ^
--@MainPath():10:5 show:
--    usr(r, p)
--    ^
--@MainPath():14:5 main:
--    show(&ys, &&xs[1])
--    ^
--@MainPath(): main
