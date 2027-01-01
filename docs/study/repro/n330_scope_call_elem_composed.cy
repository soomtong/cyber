type It:
    ns []int
type E:
    items []It
type H:
    es []E
    its []It
fn mk(n int) -> It:
    return It{ns: {n, n + 1, n + 2, n + 3, n + 4, n + 5, n + 6, n + 7}}
fn mkh() -> H:
    return H{es: {E{items: {mk(5)}}}, its: {mk(1)}}
fn (scope &H) e0() -> scope &E:
    return &self.es[0]
fn (scope &H) both() -> scope &It:
    return &self.e0().items[0]
fn main():
    h := mkh()
    v := &h.both().ns[0]
    t := h.es[0].items
    t[0] = mk(100)
    junk := []int{7777, 7777, 7777, 7777, 7777, 7777, 7777, 7777}
    print(v.*)
    print(junk.len())
