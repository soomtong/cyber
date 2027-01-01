type It:
    ns []int
type H:
    vs [2][]It
fn mk(n int) -> It:
    return It{ns: {n, n + 1, n + 2, n + 3, n + 4, n + 5, n + 6, n + 7}}
fn f(scope e &H) -> scope &It:
    p := &e.vs[0][0]
    return p
fn put(a &&It):
    a.* = mk(100)
fn main():
    h := H{vs: {{mk(1)}, {mk(2)}}}
    v := &f(&h).ns[0]
    t := h.vs[0]
    t[0] = mk(100)
    junk := []int{7777, 7777, 7777, 7777, 7777, 7777, 7777, 7777}
    print(v.*)
