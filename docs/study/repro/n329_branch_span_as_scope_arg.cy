type It:
    ns []int
type E:
    items []It
type H:
    es []E
    its []It
    rows [][]It
type W:
    s [&]It
fn mk(n int) -> It:
    return It{ns: {n, n + 1, n + 2, n + 3, n + 4, n + 5, n + 6, n + 7}}
fn mkh() -> H:
    return H{es: {E{items: {mk(5)}}, E{items: {mk(6)}}}, its: {mk(1)}, rows: {{mk(2)}, {mk(3)}}}
fn (scope &H) rowspan() -> scope [&]It:
    return self.rows[0].span()
fn (scope &H) itspan() -> scope [&]It:
    return self.its.span()
fn (scope &H) deepspan() -> scope [&]It:
    return self.es[0].items.span()
fn first(scope s [&]It) -> scope &It:
    return &s[0]
fn main():
    h := mkh()
    cube := [][]It{{mk(1)}, {mk(2)}}
    dflt := []It{mk(9)}
    k := 0
    v0 := first(if (k == 0) cube[k + 1].span() else dflt.span())
    v := &v0.ns[0]
    t := cube[1]
    t[0] = mk(100)
    junk := []int{7777, 7777, 7777, 7777, 7777, 7777, 7777, 7777}
    print(v.*)
