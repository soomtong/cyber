-- A value that a `scope` call returns with a borrow into a list in a vector field of the element it is lent (`W{a:
-- &e.rows[1][0], b: &e.vs[0][0]}`) marks that borrow too: the types do not tell every such list, so all its borrows
-- are marked (N-343 review).
type It:
    ns []int

type H:
    rows [][]int
    vs [2][]It

type W:
    a &int
    b &It

fn mk(n int) -> It:
    return It{ns: {n, n + 1}}

fn f(scope e &H) -> scope W:
    return W{a: &e.rows[1][0], b: &e.vs[0][0]}

fn show(hs &[]H, p &&[]It):
    w := f(&hs.*[0])
    p.* = {}
    junk := []It{mk(77)}
    print(w.b.ns[0])

fn main():
    hs := []H{H{rows: {{1}, {2}}, vs: {{mk(1)}, {mk(2)}}}}
    gs := hs
    show(&gs, &&hs[0].vs[0])

--cytest: panic
--panic: Cannot change `the elements of a list` while a local borrows `f(&hs.*[0])`, which shares its memory, because the borrow would point to freed memory. Change it after the last use of that local.
--
--[trace]
--core:2082:13 check_drop[It]:
--            @borrow_check(@unsafeCast(int, ptr), n * type.size(T), 'the elements of a list')
--            ^
--core:1809:9 Slice.@deinit:
--        check_drop(T, base, count)
--        ^
--core:5661:9 @destruct[[]It]:
--        val.@deinit()
--        ^
--@MainPath():23:5 show:
--    p.* = {}
--    ^
--@MainPath():30:5 main:
--    show(&gs, &&hs[0].vs[0])
--    ^
--@MainPath(): main
