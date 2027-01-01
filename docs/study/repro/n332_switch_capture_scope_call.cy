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
type Ch enum:
    case a &It
    case b int
fn (scope &H) fst() -> scope Ch:
    return Ch.a(&self.es[0].items[0])
fn main():
    h := mkh()
    switch h.fst():
        case .a |it|:
            v := &it.ns[0]
            t := h.es[0].items
            t[0] = mk(100)
            junk := []int{7777, 7777, 7777, 7777, 7777, 7777, 7777, 7777}
            print(v.*)
        else:
            print(0)
