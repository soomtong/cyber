-- A local span of managed elements that a `scope` function returns from the outer list it is lent (`s := pick(o,
-- 1)` of `scope [&]str`) marks its elements (N-369 review).
fn pick(scope o &[][]str, i int) -> scope [&]str:
    return o.*[i].span()
fn show(o &[][]str, p &&[]str, k int):
    s := pick(o, 1)
    p.* = {}
    junk := []str{"zz" + "yy"}
    print(s[0])

fn main():
    xs := [][]str{{'1' + '1', '5' + '5'}, {'2' + '2', '6' + '6'}}
    ys := xs
    show(&ys, &&xs[1], 0)

--cytest: panic
--panic: Cannot change `the elements of a list` while a local borrows `pick(o, 1)`, which shares its memory, because the borrow would point to freed memory. Change it after the last use of that local.
--
--[trace]
--core:2082:13 check_drop[str]:
--            @borrow_check(@unsafeCast(int, ptr), n * type.size(T), 'the elements of a list')
--            ^
--core:1809:9 Slice.@deinit:
--        check_drop(T, base, count)
--        ^
--core:5661:9 @destruct[[]str]:
--        val.@deinit()
--        ^
--@MainPath():7:5 show:
--    p.* = {}
--    ^
--@MainPath():14:5 main:
--    show(&ys, &&xs[1], 0)
--    ^
--@MainPath(): main
