-- Growing the inner list through a borrow (`p.append(i)` in a callee) moves its buffer, which a local borrow of its
-- element marks, so the move panics (N-239).
fn grow(p &&[]int):
    for 0..100 |i|:
        p.append(i)

fn show(o &[][]int, p &&[]int):
    r := &o.*[1][0]
    grow(p)
    print(r.*)

fn main():
    xs := [][]int{{1}, {2}}
    ys := xs
    show(&ys, &&xs[1])

--cytest: panic
--panic: Cannot change `the elements of a list` while a local borrows `o.*[1][0]`, which shares its memory, because the borrow would point to freed memory. Change it after the last use of that local.
--
--[trace]
--core:2088:9 check_free:
--        @borrow_check(@unsafeCast(int, buf), 0, '\x02the elements of a list')
--        ^
--core:2122:9 Slice.move_grow:
--        check_free(@unsafeCast(Ptr[RawBuffer[byte]], self.buf))
--        ^
--core:2110:18 Slice.reserve_own:
--        self.* = self.move_grow(new_cap)
--                 ^
--core:1964:5 Slice.append:
--    self.reserve_own(self._len + 1)
--    ^
--@MainPath():5:9 grow:
--        p.append(i)
--        ^
--@MainPath():9:5 show:
--    grow(p)
--    ^
--@MainPath():15:5 main:
--    show(&ys, &&xs[1])
--    ^
--@MainPath(): main
