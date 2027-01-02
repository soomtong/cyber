-- A local span of a list of managed elements inside an element of another list marks the header of its buffer,
-- which a removal through a borrow of the same slice checks as it destructs an element in place (N-369 review).
fn show(o &[][]str, p &&[]str):
    s := o.*[1].span()
    _ = p.pop()
    print(s[1])

fn main():
    xs := [][]str{{'1' + '1', '5' + '5'}, {'2' + '2', '6' + '6'}}
    ys := xs
    show(&ys, &&xs[1])

--cytest: panic
--panic: Cannot change `the elements of a list` while a local borrows `o.*[1]`, which shares its memory, because the borrow would point to freed memory. Change it after the last use of that local.
--
--[trace]
--core:2098:9 check_header:
--        @borrow_check(@unsafeCast(int, buf), 0, '\x03the elements of a list')
--        ^
--core:2070:13 Slice.drop_tail:
--            check_header(@unsafeCast(Ptr[RawBuffer[byte]], self.buf))
--            ^
--core:2359:13 Slice.size_down:
--            self.drop_tail()
--            ^
--core:2330:5 Slice.pop:
--    self.size_down(n-1)
--    ^
--@MainPath():5:9 show:
--    _ = p.pop()
--        ^
--@MainPath():11:5 main:
--    show(&ys, &&xs[1])
--    ^
--@MainPath(): main
