-- A branch value that holds what a `scope` call lent a trait object returns (`get(d)` of `&Dyn[Fst]`) marks its
-- borrows, though another branch holds a result that the types tell (N-343 review).
type It:
    ns []int

type Fst trait:
    fn fst() -> scope &It

type B:
    with Fst
    rows [][]It

fn (scope &B) fst() -> scope &It:
    return &self.rows[0][0]

fn mk(n int) -> It:
    return It{ns: {n, n + 1}}

fn get(scope d &Dyn[Fst]) -> scope &It:
    return d.fst()

fn firstf(scope o &[][]float) -> scope &float:
    return &o.*[1][0]

type W:
    a &float
    b &It

fn show(o &[][]float, d &Dyn[Fst], p &&[]It, k int):
    z := 0.5
    it := mk(9)
    w := if (k > 5) W{a: firstf(o), b: &it} else W{a: &z, b: get(d)}
    p.* = {}
    junk := []It{mk(77)}
    print(w.b.ns[0])

fn main():
    fs := [][]float{{1.5}, {2.5}}
    b := B{rows: {{mk(2), mk(3)}}}
    b2 := b
    show(&fs, &b2, &&b.rows[0], 0)

--cytest: panic
--panic: Cannot change `the elements of a list` while a local borrows `if (k > 5) W{a: firstf(o), b: &it} else W{a: &z, b: get(d)}`, which shares its memory, because the borrow would point to freed memory. Change it after the last use of that local.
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
--@MainPath():33:5 show:
--    p.* = {}
--    ^
--@MainPath():41:5 main:
--    show(&fs, &b2, &&b.rows[0], 0)
--    ^
--@MainPath(): main
