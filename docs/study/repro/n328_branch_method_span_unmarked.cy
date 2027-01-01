-- UAF: a span from a scope method in a branch; the span has no branch lists, so the N-320 loop skips it.
type It:
    ns []int
fn mk(n int) -> It:
    return It{ns: {n, n + 1, n + 2, n + 3, n + 4, n + 5, n + 6, n + 7}}
fn put(a &&It):
    a.* = mk(100)
type H:
    xs []It
fn (scope &H) items() -> scope [&]It:
    return self.xs.span()
fn main():
    hh := H{xs: {mk(1)}}
    h2 := hh
    h3 := H{xs: {mk(3)}}
    k := 0
    v := &(if (k == 0) hh.items() else h3.items())[0].ns[0]
    h2.xs[0] = mk(100)
    junk := []int{7777, 7777, 7777, 7777, 7777, 7777, 7777, 7777}
    print(v.*)
