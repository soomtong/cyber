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
fn main():
    h := mkh()
    xs := []It{mk(1)}
    for xs[0].ns |&v|:
        t := xs
        t[0] = mk(100)
        junk := []int{7777, 7777, 7777, 7777, 7777, 7777, 7777, 7777}
        print(v.*)
        break
