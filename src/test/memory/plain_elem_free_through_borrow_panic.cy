-- A local borrow of a plain element of a list inside a list element (`&o.*[1][0]`) marks the buffer of the inner
-- list, so releasing that buffer through a borrow of the inner list (`p.* = {}`) panics (N-239).
fn show(o &[][]int, p &&[]int):
    r := &o.*[1][0]
    p.* = {}
    print(r.*)

fn main():
    xs := [][]int{{1}, {2}}
    ys := xs
    show(&ys, &&xs[1])

--cytest: panic
--panic: Cannot change `the elements of a list` while a local borrows `o.*[1][0]`, which shares its memory, because the borrow would point to freed memory. Change it after the last use of that local.
--
--[trace]
--core:2091:9 check_free:
--        @borrow_check(@unsafeCast(int, buf), 0, '\x02the elements of a list')
--        ^
--core:1820:9 Slice.@deinit:
--        check_free(@unsafeCast(Ptr[RawBuffer[byte]], self.buf))
--        ^
--core:5652:9 @destruct[[]int]:
--        val.@deinit()
--        ^
--@MainPath():5:5 show:
--    p.* = {}
--    ^
--@MainPath():11:5 main:
--    show(&ys, &&xs[1])
--    ^
--@MainPath(): main
