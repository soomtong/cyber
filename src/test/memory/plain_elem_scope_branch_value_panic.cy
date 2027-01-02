-- A local that keeps a branch value holding what `scope` functions return from lists of different types (`W{a: fa(o), ...}`
-- or `W{a: fb(q), ...}`) marks every borrow in it (security review of N-343).
type It:
    ns []int

type W:
    a &int
    b &int

fn fa(scope o &[][]int) -> scope &int:
    return &o.*[1][0]

fn fb(scope o &[]It) -> scope &int:
    return &o.*[0].ns[0]

fn show(o &[][]int, q &[]It, p &&[]int):
    w := if (p.len() > 9) W{a: fa(o), b: fa(o)} else W{a: fb(q), b: fb(q)}
    p.* = {}
    junk := []int{99}
    print(w.b.* + w.a.*)

fn main():
    xs := [][]int{{1, 5}, {2, 6}}
    ys := xs
    its := []It{It{ns: {3, 4}}}
    ws := its
    show(&ys, &ws, &&its[0].ns)

--cytest: panic
--panic: Cannot change `the elements of a list` while a local borrows `if (p.len() > 9) W{a: fa(o), b: fa(o)} else W{a: fb(q), b: fb(q)}`, which shares its memory, because the borrow would point to freed memory. Change it after the last use of that local.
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
--@MainPath():18:5 show:
--    p.* = {}
--    ^
--@MainPath():27:5 main:
--    show(&ys, &ws, &&its[0].ns)
--    ^
--@MainPath(): main
