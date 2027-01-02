-- A local given a value out of its own borrow into an inner list (`r = idi(r)` of `&o.*[1][0]`) keeps the marks of
-- that list, so replacing the list through a borrow panics (N-370).
fn idi(scope e &int) -> scope &int:
    return e

fn show(o &[][]int, p &&[]int):
    var r &int = &o.*[1][0]
    r = idi(r)
    p.* = {}
    junk := []int{99}
    print(r.*)

fn main():
    xs := [][]int{{1, 5}, {2, 6}}
    ys := xs
    show(&ys, &&xs[1])

--cytest: panic
--panic: Cannot change `the elements of a list` while a local borrows `o.*[1][0]`, which shares its memory, because the borrow would point to freed memory. Change it after the last use of that local.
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
--    show(&ys, &&xs[1])
--    ^
--@MainPath(): main
