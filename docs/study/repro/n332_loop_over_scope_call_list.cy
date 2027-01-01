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
fn (scope &H) fst() -> scope &[]int:
    return &self.es[0].items[0].ns
fn main():
    h := mkh()
    for h.fst() |&v|:
        t := h.es[0].items
        t[0] = mk(100)
        junk := []int{7777, 7777, 7777, 7777, 7777, 7777, 7777, 7777}
        print(v.*)
        break
