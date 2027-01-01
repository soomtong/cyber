-- FALSE POSITIVE (new in 2150c15d): an exclusive list borrow that a scope call returns, passed straight to a
-- mutator. Expected 2 (761e6c6c prints 2); `repE(&&t.es)` works. Also remE (remove), repE(&&t.el().*), repE(idl(t.el())).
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
fn main():
    t := H{es: {E{items: {It{ns: {1}}, It{ns: {2}}}}, E{items: {}}}}
    repE(t.el())
    print(t.es.len())
