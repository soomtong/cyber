-- The default of `!else` lent to a `scope` call whose result a local keeps marks its list, beside the lists that the
-- `scope` call of the result side lends (N-356).
type It:
    ns []int
fn mk(n int) -> It:
    return It{ns: {n, n + 1, n + 2, n + 3, n + 4, n + 5, n + 6, n + 7}}
fn first(scope xs &[]It) -> scope &It:
    return &xs[0]
fn fl(scope xs &[]It, n int) -> scope !&[]It:
    if n > 5:
        return error.Big
    return xs
global ga []It = {}
global gb []It = {}
fn main():
    a := []It{mk(1), mk(2)}
    ga = a
    b := []It{mk(3)}
    gb = b
    n := 9
    v := &first(fl(&b, n) !else &a).ns[0]
    ga[0] = mk(100)
    junk := []int{7777, 7777, 7777, 7777, 7777, 7777, 7777, 7777}
    print(v.*)

--cytest: panic
--panic: Cannot change `ga[0]` while a local borrows `first(fl(&b, n) !else &a)`, which shares its memory, because the borrow would point to freed memory. Change it after the last use of that local.
--
--[trace]
--@MainPath():22:5 main:
--    ga[0] = mk(100)
--    ^
--@MainPath(): main
