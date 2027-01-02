-- A borrow of an element of a plain list in what a `scope` method returns (`v := &g.g0().ns[0]`, `g &G`) marks the
-- target of the borrow (N-239 review).
type It:
    ns []int
type G:
    its []It
fn (scope &G) g0() -> scope &It:
    return &self.its[0]
fn idi(scope e &int) -> scope &int:
    return e
fn f(g &G, p &&[]int):
    v := &g.g0().ns[0]
    p.* = {}
    junk := []int{99}
    print(v.*)
fn main():
    g := G{its: {It{ns: {1, 2}}}}
    h := g
    f(&h, &&g.its[0].ns)

--cytest: panic
--panic: Cannot change `the elements of a list` while a local borrows `g.g0().ns[0]`, which shares its memory, because the borrow would point to freed memory. Change it after the last use of that local.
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
--@MainPath():13:5 f:
--    p.* = {}
--    ^
--@MainPath():19:5 main:
--    f(&h, &&g.its[0].ns)
--    ^
--@MainPath(): main
