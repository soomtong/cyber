-- A payload of a choice that keeps what a `scope` function returns from the outer list it is lent (`c :=
-- C.a(first(o))`) marks what the payload points to (N-239 review).
fn first(scope o &[][]int) -> scope &int:
    return &o.*[1][0]

type C enum:
    case a &int
    case b int

fn show(o &[][]int, p &&[]int):
    c := C.a(first(o))
    p.* = {}
    junk := []int{99}
    switch c:
        case .a |r|: print(r.*)
        else: print(0)

fn main():
    xs := [][]int{{1, 5}, {2, 6}}
    ys := xs
    show(&ys, &&xs[1])

--cytest: panic
--panic: Cannot change `the elements of a list` while a local borrows `C.a(first(o))`, which shares its memory, because the borrow would point to freed memory. Change it after the last use of that local.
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
--@MainPath():12:5 show:
--    p.* = {}
--    ^
--@MainPath():21:5 main:
--    show(&ys, &&xs[1])
--    ^
--@MainPath(): main
