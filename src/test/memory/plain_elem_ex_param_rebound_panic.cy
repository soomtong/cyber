-- The target of a `&&B` parameter whose `B` holds borrows can be rebound by code that gets the borrow (`setq(b,
-- &o.*[1])`), so it is never taken as what the caller lent (N-371): a borrow into `b.q.*` is marked.
type B:
    q &[]int
fn usr(r &int, p &&[]int):
    p.* = {}
    junk := []int{99}
    print(r.*)
fn setq(b &&B, scope o &[]int):
    b.q = o
fn show(b &&B, scope o &[][]int, p &&[]int):
    setq(b, &o.*[1])
    usr(&b.q.*[0], p)
fn main():
    xs := [][]int{{1, 5}, {2, 6}}
    ys := xs
    z := []int{7}
    bb := B{q: &z}
    show(&&bb, &ys, &&xs[1])

--cytest: panic
--panic: Cannot change `the elements of a list` while a call or a loop up the stack borrows `b.q.*[0]`, which shares its memory, because the borrow would point to freed memory. Change it after that call or loop ends.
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
--@MainPath():13:5 show:
--    usr(&b.q.*[0], p)
--    ^
--@MainPath():19:5 main:
--    show(&&bb, &ys, &&xs[1])
--    ^
--@MainPath(): main
