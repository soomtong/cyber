-- What a `scope` call returns out of a list behind a borrow field of what it is lent (`hq(b)` of `&b.q.*[0]`) is
-- marked during the call (N-372). It read freed memory.
type B:
    q &[]int
fn usr(r &int, p &&[]int):
    p.* = {}
    junk := []int{99}
    print(r.*)
fn setq(b &&B, scope o &[]int):
    b.q = o
fn hq(scope b &&B) -> scope &int:
    return &b.q.*[0]
fn show(b &&B, scope o &[][]int, p &&[]int):
    setq(b, &o.*[1])
    usr(hq(b), p)
fn main():
    xs := [][]int{{1, 5}, {2, 6}}
    ys := xs
    z := []int{7}
    bb := B{q: &z}
    show(&&bb, &ys, &&xs[1])

--cytest: panic
--panic: Cannot change `the elements of a list` while a call or a loop up the stack borrows `hq(b)`, which shares its memory, because the borrow would point to freed memory. Change it after that call or loop ends.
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
--@MainPath():15:5 show:
--    usr(hq(b), p)
--    ^
--@MainPath():21:5 main:
--    show(&&bb, &ys, &&xs[1])
--    ^
--@MainPath(): main
