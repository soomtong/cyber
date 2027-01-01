-- A branch expression inside a literal that an option is made with (`d3(?P2(P2{a: &c, b: if (k == 0) &cl[0] else &e}))`)
-- is checked like one in a plain literal (N-357 review).
type It:
    ns []int
fn mk(n int) -> It:
    return It{ns: {n, n + 1, n + 2, n + 3, n + 4, n + 5, n + 6, n + 7}}
type D:
    its []It
fn md() -> D:
    return D{its: {mk(1), mk(2)}}
type P2:
    a &D
    b &D
type P3:
    n int
    p P2
type H:
    op ?P2
    od ?&D
fn d2(scope p P2) -> scope &It:
    return &p.b.its[0]
fn d3(scope p ?P2) -> scope &It:
    return &p.?.b.its[0]
fn d4(scope p P3) -> scope &It:
    return &p.p.b.its[0]
fn dv(scope p [2]&D) -> scope &It:
    return &p[1].its[0]
fn dd(scope p &D) -> scope &It:
    return &p.its[0]
fn pickd(scope xs &[]D) -> scope &D:
    return &xs[0]
fn mkp2(scope xs &[]D) -> scope P2:
    return P2{a: &xs[0], b: &xs[0]}
fn fres(scope xs &[]D, ok bool) -> scope !&D:
    if !ok:
        return error.Bad
    return &xs[0]
fn fopt(scope xs &[]D, ok bool) -> scope ?P2:
    if !ok:
        return none
    return P2{a: &xs[0], b: &xs[0]}
fn main():
    c := md()
    e := md()
    cl := []D{md(), md()}
    k := 0
    v := &d3(?P2(P2{a: &c, b: if (k == 0) &cl[0] else &e})).ns[0]
    t := cl[0].its
    t[0] = mk(100)
    junk := []int{7777, 7777, 7777, 7777, 7777, 7777, 7777, 7777}
    print(v.*)

--cytest: error
--CompileError: `cl[0]` borrows into the elements of a list, which copies of the list share. A later call or change in this statement could replace the element before the borrow is checked. Take the borrow in a statement of its own, or after that call.
--
--@MainPath():47:43:
--    v := &d3(?P2(P2{a: &c, b: if (k == 0) &cl[0] else &e})).ns[0]
--                                          ^~~~~~
--
