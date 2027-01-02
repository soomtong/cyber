-- A span of a slice of plain data in an element of a list taken through a borrow that a field of a local holds
-- (`b.q.span()` of `b := B{q: &o.*[k+1]}`) marks the buffer of the slice (N-239 review).
type B:
    q &[]int
fn show(o &[][]int, p &&[]int, k int):
    b := B{q: &o.*[k+1]}
    s := b.q.span()
    p.* = {}
    junk := []int{99}
    print(s[0])

fn main():
    xs := [][]int{{1, 5}, {2, 6}}
    ys := xs
    show(&ys, &&xs[1], 0)

--cytest: panic
--panic: Cannot change `the elements of a list` while a local borrows `b.q.span()`, which shares its memory, because the borrow would point to freed memory. Change it after the last use of that local.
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
--@MainPath():15:5 main:
--    show(&ys, &&xs[1], 0)
--    ^
--@MainPath(): main
