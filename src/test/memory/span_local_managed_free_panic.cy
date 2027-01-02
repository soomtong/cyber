-- A local span of a list of managed elements inside an element of another list (`s := o.*[1].span()` of `o
-- &[][]str`) marks the header of its buffer, which a borrow of the same slice then releases (N-369).
fn show(o &[][]str, p &&[]str):
    s := o.*[1].span()
    p.* = {}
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
--core:1810:9 Slice.@deinit:
--        check_free(buf)
--        ^
--core:5652:9 @destruct[[]str]:
--        val.@deinit()
--        ^
--@MainPath():5:5 show:
--    p.* = {}
--    ^
--@MainPath():11:5 main:
--    show(&ys, &&xs[1])
--    ^
--@MainPath(): main
