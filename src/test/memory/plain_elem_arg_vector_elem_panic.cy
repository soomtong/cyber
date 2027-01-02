-- A borrow into a vector in a list of plain data behind a local borrow (`&q.*[0][1]` of `[][2]int`) marks the buffer
-- of the list during the call (N-372). It read freed memory.
fn usr(r &int, p &&[][2]int):
    p.* = {}
    junk := [][2]int{{99, 98}}
    print(r.*)
fn show(o &[][][2]int, p &&[][2]int):
    q := &o.*[1]
    usr(&q.*[0][1], p)
fn main():
    xs := [][][2]int{{{1, 5}}, {{2, 6}}}
    ys := xs
    show(&ys, &&xs[1])

--cytest: panic
--panic: Cannot change `the elements of a list` while a call or a loop up the stack borrows `q.*[0][1]`, which shares its memory, because the borrow would point to freed memory. Change it after that call or loop ends.
--
--[trace]
--core:2092:9 check_free:
--        @borrow_check(@unsafeCast(int, buf), 0, '\x02the elements of a list')
--        ^
--core:1820:9 Slice.@deinit:
--        check_free(@unsafeCast(Ptr[RawBuffer[byte]], self.buf))
--        ^
--core:5661:9 @destruct[[][2]int]:
--        val.@deinit()
--        ^
--@MainPath():4:5 usr:
--    p.* = {}
--    ^
--@MainPath():9:5 show:
--    usr(&q.*[0][1], p)
--    ^
--@MainPath():13:5 main:
--    show(&ys, &&xs[1])
--    ^
--@MainPath(): main
