-- A borrow of an element of a list field read through a local borrow of an element of a list (`&q.xs[0]` of `q :=
-- &o.*[1]`) marks the buffer of the field (N-239 review).
type R:
    xs []int
    n int
fn show(o &[]R, p &&[]int, k int):
    q := &o.*[1]
    r := &q.xs[0]
    p.* = {}
    junk := []int{99}
    print(r.*)

fn main():
    xs := []R{R{xs: {1, 5}, n: 1}, R{xs: {2, 6}, n: 2}}
    ys := xs
    show(&ys, &&xs[1].xs, 0)

--cytest: panic
--panic: Cannot change `the elements of a list` while a local borrows `q.xs[0]`, which shares its memory, because the borrow would point to freed memory. Change it after the last use of that local.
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
--@MainPath():9:5 show:
--    p.* = {}
--    ^
--@MainPath():16:5 main:
--    show(&ys, &&xs[1].xs, 0)
--    ^
--@MainPath(): main
