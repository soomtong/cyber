-- A `?else` whose option side is a field (`first(h.o ?else &a)`) gives a list that the branch expression cannot
-- tell, so a local cannot keep what a `scope` call returns from it (N-359).
type It:
    ns []int
fn mk(n int) -> It:
    return It{ns: {n, n + 1, n + 2, n + 3, n + 4, n + 5, n + 6, n + 7}}
fn first(scope xs &[]It) -> scope &It:
    return &xs[0]
fn nth(scope xs &[]It, i int) -> scope &It:
    return &xs[i]
fn fl(scope xs &[]It, n int) -> scope !&[]It:
    if n > 5:
        return error.Big
    return xs
fn fo(scope xs &[]It, n int) -> scope ?&[]It:
    if n > 5:
        return none
    return xs
fn idl(scope xs &[]It) -> scope &[]It:
    return xs
global ga []It = {}
global gb []It = {}
global gc []It = {}
fn junkf():
    junk := []int{7777, 7777, 7777, 7777, 7777, 7777, 7777, 7777}
fn setnone(o &&?&[]It) -> int:
    o.* = none
    return 0
type Ho:
    o ?&[]It
fn gl(xs &[]It):
    ga[0] = mk(100)
    gb[0] = mk(100)
    junkf()
    print(xs[0].ns[0])
fn gr(r &int):
    ga[0] = mk(100)
    gb[0] = mk(100)
    junkf()
    print(r.*)
fn git(r &It):
    ga[0] = mk(100)
    gb[0] = mk(100)
    junkf()
    print(r.ns[0])
type Bk:
    l &[]It
fn stash(dst &&Bk, scope xs &[]It, n int) -> scope ?&[]It:
    dst.l = xs
    if n > 5:
        return none
    return xs
fn stashr(dst &&Bk, scope xs &[]It, n int) -> scope !&[]It:
    dst.l = xs
    if n > 5:
        return error.Big
    return xs
fn main():
    a := []It{mk(1), mk(2)}
    ga = a
    b := []It{mk(3), mk(4)}
    gb = b
    c := []It{mk(5), mk(6)}
    gc = c
    h := Ho{o: none}
    v := &first(h.o ?else &a).ns[0]
    ga[0] = mk(100)
    junk := []int{7777, 7777, 7777, 7777, 7777, 7777, 7777, 7777}
    print(v.*)

--cytest: error
--CompileError: `h.o ?else &a` gives a list that a branch expression cannot tell, so what the call returns from it cannot be checked. Keep the value of the branch expression in a local first.
--
--@MainPath():66:17:
--    v := &first(h.o ?else &a).ns[0]
--                ^~~~~~~~~~~~
--
