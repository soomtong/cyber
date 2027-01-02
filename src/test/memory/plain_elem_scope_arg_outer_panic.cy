-- A call with a `scope` result that can point into an inner list (`usr2(first(o), p)`) inside the arguments of an
-- outer call whose earlier argument runs code (`eat2(first(o), ...)`) marks it once the outer arguments are evaluated
-- (N-372). It read freed memory.
fn first(scope o &[][]int) -> scope &int:
    return &o.*[1][0]
fn usr2(r &int, p &&[]int) -> int:
    p.* = {}
    junk := []int{99}
    return r.*
fn eat2(a &int, b int):
    print(a.* + b)
fn show(o &[][]int, p &&[]int):
    eat2(first(o), usr2(first(o), p))
fn main():
    xs := [][]int{{1, 5}, {2, 6}}
    ys := xs
    show(&ys, &&xs[1])

--cytest: panic
--panic: Cannot change `the elements of a list` while a call or a loop up the stack borrows `first(o)`, which shares its memory, because the borrow would point to freed memory. Change it after that call or loop ends.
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
--@MainPath():7:5 usr2:
--    p.* = {}
--    ^
--@MainPath():13:20 show:
--    eat2(first(o), usr2(first(o), p))
--                   ^
--@MainPath():17:5 main:
--    show(&ys, &&xs[1])
--    ^
--@MainPath(): main
