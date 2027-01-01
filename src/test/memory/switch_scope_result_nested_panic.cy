-- A `switch` over a nested `scope` call (`idc(t.c0())`) marks the list that the inner call lends in a case that
-- borrows from it (N-355).
type It:
    ns []int
type C enum:
    case a It
    case b int
type H:
    cs []C
global gc []C = {}
fn mk(n int) -> It:
    return It{ns: {n, n + 1, n + 2, n + 3, n + 4, n + 5, n + 6, n + 7}}
fn (scope &H) c0() -> scope &C:
    return &self.cs[0]
fn (scope &&H) c0x() -> scope &&C:
    return &&self.cs[0]
fn idc(scope r &C) -> scope &C:
    return r
fn via(t &H, k int):
    if k == 0:
        switch t.c0().*:
            case .a |&it|:
                gc[0] = C.b(1)
                junk := []int{7777, 7777, 7777, 7777, 7777, 7777, 7777, 7777}
                print(it.ns[0])
            case .b |n|:
                print(n)
    else:
        switch idc(t.c0()).*:
            case .a |&it|:
                gc[0] = C.b(1)
                junk := []int{7777, 7777, 7777, 7777, 7777, 7777, 7777, 7777}
                print(it.ns[0])
            case .b |n|:
                print(n)
fn main():
    var t H = H{cs: {C.a(mk(1)), C.b(2)}}
    gc = t.cs
    switch idc(t.c0()).*:
        case .a |&it|:
            gc[0] = C.b(1)
            junk := []int{7777, 7777, 7777, 7777, 7777, 7777, 7777, 7777}
            print(it.ns[0])
        case .b |n|:
            print(n)

--cytest: panic
--panic: Cannot change `gc[0]` while a local borrows `idc(t.c0()).*`, which shares its memory, because the borrow would point to freed memory. Change it after the last use of that local.
--
--[trace]
--@MainPath():41:13 main:
--            gc[0] = C.b(1)
--            ^
--@MainPath(): main
