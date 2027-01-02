-- So does a loop over it (`for v[1].* |x|`), N-370.
type Q:
    q &[]int
    n int
type QQ:
    a Q
type V:
    v [2]&[]int
type O:
    q ?&[]int
fn idi(scope e &int) -> scope &int:
    return e
fn sp(scope r &[]int) -> scope [&]int:
    return r.span()
fn qq(scope b &Q) -> scope &[]int:
    return b.q

fn show(o &[][]int, p &&[]int, k int):
    v := [2]&[]int{&o.*[0], &o.*[1]}
    for v[1].* |x|:
        p.* = {}
        junk := []int{99}
        print(x)
fn main():
    xs := [][]int{{1, 5}, {2, 6}}
    ys := xs
    show(&ys, &&xs[1], 0)

--cytest: panic
--panic: Cannot change `the elements of a list` while a call or a loop up the stack borrows `v[1].*`, which shares its memory, because the borrow would point to freed memory. Change it after that call or loop ends.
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
--@MainPath():21:9 show:
--        p.* = {}
--        ^
--@MainPath():27:5 main:
--    show(&ys, &&xs[1], 0)
--    ^
--@MainPath(): main
