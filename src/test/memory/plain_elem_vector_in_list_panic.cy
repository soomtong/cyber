-- An element of a vector in a slice of plain data in an element of a list (`&o.*[1][0][1]` of `[][][2]int`) is in
-- the buffer of that slice too (N-239 review).
fn show(o &[][][2]int, p &&[][2]int):
    r := &o.*[1][0][1]
    p.* = {}
    junk := [][2]int{{99, 98}}
    print(r.*)

fn main():
    xs := [][][2]int{{{1, 2}}, {{3, 4}}}
    ys := xs
    show(&ys, &&xs[1])

--cytest: panic
--panic: Cannot change `the elements of a list` while a local borrows `o.*[1][0][1]`, which shares its memory, because the borrow would point to freed memory. Change it after the last use of that local.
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
--@MainPath():5:5 show:
--    p.* = {}
--    ^
--@MainPath():12:5 main:
--    show(&ys, &&xs[1])
--    ^
--@MainPath(): main
