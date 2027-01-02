-- A loop over what a method of a trait object returns (`for d.row(1) |x|`) marks the elements through the hidden
-- local of the loop, since the result can be in an inner list (N-239 review).
type C trait:
    fn at(i int) -> scope &int
    fn row(i int) -> scope [&]int
    fn list(i int) -> scope &[]int
type HC:
    with C
    xs [][]int
fn (scope &HC) at(i int) -> scope &int: return &self.xs[1][i]
fn (scope &HC) row(i int) -> scope [&]int: return self.xs[i].span()
fn (scope &HC) list(i int) -> scope &[]int: return &self.xs[i]
fn show(d ^Dyn[C], p &&[]int):
    for d.row(1) |x|:
        p.* = {}
        junk := []int{99}
        print(x)

fn main():
    h := ^HC{xs: {{1, 5}, {2, 6}}}
    h2 := ^HC{xs: h.xs}
    show(h2, &&h.xs[1])

--cytest: panic
--panic: Cannot change `the elements of a list` while a call or a loop up the stack borrows `d.row(1)`, which shares its memory, because the borrow would point to freed memory. Change it after that call or loop ends.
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
--@MainPath():15:9 show:
--        p.* = {}
--        ^
--@MainPath():22:5 main:
--    show(h2, &&h.xs[1])
--    ^
--@MainPath(): main
