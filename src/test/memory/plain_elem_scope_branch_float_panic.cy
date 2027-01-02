-- A branch argument that gives a `scope` result out of an inner list of floats is marked even when no other check is
-- needed (`needsChecks` counts the marks, N-372). It read freed memory.
fn first(scope o &[][]float) -> scope &float:
    return &o.*[1][0]
fn second(scope o &[][]float) -> scope &float:
    return &o.*[0][0]
fn usr(r &float, p &&[]float):
    p.* = {}
    junk := []float{99.0}
    print(r.*)
fn show(o &[][]float, p &&[]float):
    usr(if (p.*.len() > 0) first(o) else second(o), p)
fn main():
    xs := [][]float{{1.5}, {2.5}}
    ys := xs
    show(&ys, &&xs[1])

--cytest: panic
--panic: Cannot change `the elements of a list` while a call or a loop up the stack borrows `if (p.*.len() > 0) first(o) else second(o)`, which shares its memory, because the borrow would point to freed memory. Change it after that call or loop ends.
--
--[trace]
--core:2092:9 check_free:
--        @borrow_check(@unsafeCast(int, buf), 0, '\x02the elements of a list')
--        ^
--core:1820:9 Slice.@deinit:
--        check_free(@unsafeCast(Ptr[RawBuffer[byte]], self.buf))
--        ^
--core:5661:9 @destruct[[]float]:
--        val.@deinit()
--        ^
--@MainPath():8:5 usr:
--    p.* = {}
--    ^
--@MainPath():12:5 show:
--    usr(if (p.*.len() > 0) first(o) else second(o), p)
--    ^
--@MainPath():16:5 main:
--    show(&ys, &&xs[1])
--    ^
--@MainPath(): main
