-- A local span of a list of managed elements inside an element of another list marks the header of its buffer,
-- which a borrow of the same slice then moves by growing it (N-369).
fn show(o &[][]str, p &&[]str):
    s := o.*[1].span()
    for 0..20 |i|:
        p.append('x')
    print(s[1])

fn main():
    xs := [][]str{{'1', '5'}, {'2', '6'}}
    ys := xs
    show(&ys, &&xs[1])

--cytest: panic
--panic: Cannot change `the elements of a list` while a local borrows `o.*[1]`, which shares its memory, because the borrow would point to freed memory. Change it after the last use of that local.
--
--[trace]
--core:2091:9 check_free:
--        @borrow_check(@unsafeCast(int, buf), 0, '\x02the elements of a list')
--        ^
--core:2124:5 Slice.move_grow:
--    check_free(@unsafeCast(Ptr[RawBuffer[byte]], self.buf))
--    ^
--core:2113:18 Slice.reserve_own:
--        self.* = self.move_grow(new_cap)
--                 ^
--core:1966:5 Slice.append:
--    self.reserve_own(self._len + 1)
--    ^
--@MainPath():6:9 show:
--        p.append('x')
--        ^
--@MainPath():12:5 main:
--    show(&ys, &&xs[1])
--    ^
--@MainPath(): main
