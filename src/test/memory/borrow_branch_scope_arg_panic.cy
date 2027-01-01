-- A `scope` call whose argument is a branch expression marks the lists of the branch that ran, for a local that keeps
-- the result (`v := &first(if (k < 1) &xs[k] else &b).ns[0]` does not read `xs[9]`) and for a call that takes it
-- (N-336).
type It:
    ns []int
fn mk(n int) -> It:
    return It{ns: {n, n + 1, n + 2, n + 3, n + 4, n + 5, n + 6, n + 7}}
fn first(scope xs &[]It) -> scope &It:
    return &xs[0]
global ga []It = {}
fn h(r &int):
    ga[0] = mk(100)
    junk := []int{7777, 7777, 7777, 7777, 7777, 7777, 7777, 7777}
    print(r.*)
fn main():
    a := []It{mk(1), mk(2)}
    ga = a
    xs := [][]It{a}
    b := []It{mk(3), mk(4)}
    k := 9
    v := &first(if (k < 1) &xs[k] else &b).ns[0]
    print(v.*)
    k = 0
    h(&first(if (k == 0) &a else &b).ns[0])

--cytest: panic
--panic: Cannot change `ga[0]` while a call or a loop up the stack borrows `first(if (k == 0) &a else &b).ns[0]`, which shares its memory, because the borrow would point to freed memory. Change it after that call or loop ends.
--
--[trace]
--@MainPath():12:5 h:
--    ga[0] = mk(100)
--    ^
--@MainPath():24:5 main:
--    h(&first(if (k == 0) &a else &b).ns[0])
--    ^
--@MainPath(): main
