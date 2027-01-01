type It:
    ns []int
type E:
    items []It
type H:
    es []?E
global ge []?E = {}
fn mk(n int) -> It:
    return It{ns: {n, n + 1, n + 2, n + 3, n + 4, n + 5, n + 6, n + 7}}
fn (scope &&H) e0() -> scope &&E:
    return &&self.es[0].?
fn setE(r &&E):
    ge[0] = none
    junk := []It{mk(7777), mk(7777)}
    print(r.items[0].ns[0])
fn main():
    var t H = H{es: {E{items: {mk(1)}}}}
    ge = t.es
    setE(&&t.es[0].?)
