-- Hole (old and new): a call through a trait object does not mark what it lends. (a) a trait method with its own
-- `scope` parameter (`d.it(&e)`), (b) a `scope` function that takes `&Dyn[T]` (`viad(&b)`), also when it calls a
-- default method (N-335 covers only the call on the concrete type). Prints 1, 6148914691236517205, 7777 twice.
type It:
    ns []int
fn mk(n int) -> It:
    return It{ns: {n, n + 1, n + 2, n + 3, n + 4, n + 5, n + 6, n + 7}}
type E:
    items []It
type Sel trait:
    fn it(scope e &E) -> scope &It
type S:
    with Sel
    n int
fn (&S) it(scope e &E) -> scope &It:
    return &e.items[0]
type Fst trait:
    fn fst() -> scope &It
    fn via() -> scope &It:
        return self.fst()
type B:
    with Fst
    its []It
fn (scope &B) fst() -> scope &It:
    return &self.its[0]
fn viad(scope d &Dyn[Fst]) -> scope &It:
    return d.via()
fn main():
    s := S{n: 1}
    var d &Dyn[Sel] = &s
    e := E{items: {mk(1), mk(2)}}
    v := &d.it(&e).ns[0]
    print(v.*)
    t := e.items
    t[0] = mk(100)
    junk := []int{7777, 7777, 7777, 7777, 7777, 7777, 7777, 7777}
    print(v.*)
    print(junk[0])
    b := B{its: {mk(1), mk(2)}}
    w := &viad(&b).ns[0]
    print(w.*)
    t2 := b.its
    t2[0] = mk(100)
    junk2 := []int{7777, 7777, 7777, 7777, 7777, 7777, 7777, 7777}
    print(w.*)
    print(junk2[0])
