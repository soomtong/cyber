-- A local that keeps a borrow of an element of the span that a `scope` function returns from the outer list it is
-- lent (`r := &pick(o, 1)[0]`) marks the target of the borrow (N-239 review).
fn pick(scope o &[][]int, i int) -> scope [&]int:
    return o.*[i].span()
fn show(o &[][]int, p &&[]int, k int):
    r := &pick(o, 1)[0]
    p.* = {}
    junk := []int{99}
    print(r.*)

fn main():
    xs := [][]int{{1, 5}, {2, 6}}
    ys := xs
    show(&ys, &&xs[1], 0)

--cytest: panic
--panic: Cannot change `the elements of a list` while a local borrows `pick(o, 1)[0]`, which shares its memory, because the borrow would point to freed memory. Change it after the last use of that local.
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
--@MainPath():7:5 show:
--    p.* = {}
--    ^
--@MainPath():14:5 main:
--    show(&ys, &&xs[1], 0)
--    ^
--@MainPath(): main
