-- What a `scope` function returns from a list inside an element of the list it is lent, passed straight to a call
-- with an exclusive borrow that can free that list (`usr(idi(first(o)), p)`), is marked while the call runs (N-370).
fn first(scope o &[][]int) -> scope &int:
    return &o.*[1][0]

fn idi(scope e &int) -> scope &int:
    return e

fn usr(r &int, p &&[]int):
    p.* = {}
    junk := []int{99}
    print(r.*)

fn show(o &[][]int, p &&[]int):
    usr(idi(first(o)), p)

fn main():
    xs := [][]int{{1, 5}, {2, 6}}
    ys := xs
    show(&ys, &&xs[1])

--cytest: panic
--panic: Cannot change `the elements of a list` while a call or a loop up the stack borrows `idi(first(o))`, which shares its memory, because the borrow would point to freed memory. Change it after that call or loop ends.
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
--@MainPath():10:5 usr:
--    p.* = {}
--    ^
--@MainPath():15:5 show:
--    usr(idi(first(o)), p)
--    ^
--@MainPath():20:5 main:
--    show(&ys, &&xs[1])
--    ^
--@MainPath(): main
