-- An exclusive borrow that a `scope` call returns, passed straight to a function that changes what it points to
-- (`repE(t.el())` of `&&self.es`, `setE(ide(&&t.es[0]))`), is not marked where the callee can change it. Only the lists
-- around it are (N-353). One in a list inside an element is refused (`borrow_scope_ex_result_recursive_error.cy`). A list
-- of a recursive type that is the target itself is not marked either (`kl()`).
type It:
    ns []int
type E:
    items []It
type H:
    es []E
fn (scope &&H) el() -> scope &&[]E:
    return &&self.es
fn (scope &&H) e0() -> scope &&E:
    return &&self.es[0]
fn (scope &&H) il() -> scope &&[]It:
    return &&self.es[0].items
fn (scope &&H) i0() -> scope &&It:
    return &&self.es[0].items[0]
fn (scope &&H) nl() -> scope &&[]int:
    return &&self.es[0].items[0].ns
fn (scope &&H) n0() -> scope &&int:
    return &&self.es[0].items[0].ns[0]
fn idl(scope r &&[]E) -> scope &&[]E:
    return r
fn ide(scope r &&E) -> scope &&E:
    return r
fn repE(r &&[]E):
    r[0] = E{items: {}}
fn remE(r &&[]E):
    r.remove(0)
fn appE(r &&[]E):
    r.append(E{items: {}})
fn setE(r &&E):
    r.* = E{items: {}}
fn setEi(r &&E):
    r.items = {It{ns: {1}}}
fn setEii(r &&E):
    r.items[0] = It{ns: {1}}
fn repI(r &&[]It):
    r[0] = It{ns: {5}}
fn remI(r &&[]It):
    r.remove(0)
fn setI(r &&It):
    r.* = It{ns: {6}}
fn setIn(r &&It):
    r.ns = {7}
fn repN(r &&[]int):
    r.* = {1, 2, 3}
fn setN(r &&int):
    r.* = 4
type N:
    v    int
    kids []N
fn (scope &&N) kl() -> scope &&[]N:
    return &&self.kids
fn repK(r &&[]N):
    r[0] = N{v: 9, kids: {}}
    r.append(N{v: 10, kids: {}})
fn mkh() -> H:
    return H{es: {E{items: {It{ns: {1}}, It{ns: {2}}}}, E{items: {}}}}
fn main():
    var t H = mkh()
    repE(t.el())
    repE(&&t.el().*)
    repE(idl(t.el()))
    appE(t.el())
    remE(t.el())
    print(t.es.len())
    t = mkh()
    setE(ide(&&t.es[0]))
    setE(ide(t.e0()))
    setE(t.e0())
    setEi(t.e0())
    setEii(t.e0())
    print(t.es[0].items[0].ns[0])
    t = mkh()
    repI(t.il())
    remI(t.il())
    print(t.es[0].items[0].ns[0])
    var n N = N{v: 0, kids: {N{v: 1, kids: {N{v: 2, kids: {}}}}}}
    repK(n.kl())
    print(n.kids.len())

--cytest: pass
