-- A parameter that the body rebinds (`q = &o.*[1]`) is a local borrow for the marks of a plain list
-- (`borrowFromLocal`, N-218): a local that keeps `first(q)` marks the list. It read freed memory.
fn first(scope o &[]int) -> scope &int:
    return &o.*[0]
fn show(q &[]int, o &[][]int, p &&[]int):
    q = &o.*[1]
    r := first(q)
    p.* = {}
    junk := []int{99}
    print(r.*)
fn main():
    xs := [][]int{{1, 5}, {2, 6}}
    ys := xs
    z := []int{7}
    show(&z, &ys, &&xs[1])

--cytest: panic
--panic: Cannot change `the elements of a list` while a local borrows `first(q)`, which shares its memory, because the borrow would point to freed memory. Change it after the last use of that local.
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
--    show(&z, &ys, &&xs[1])
--    ^
--@MainPath(): main
