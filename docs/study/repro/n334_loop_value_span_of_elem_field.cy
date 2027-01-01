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
type D:
    cube [][][]It
    its []It
fn mkd() -> D:
    return D{cube: {{{mk(1)}, {mk(2)}}}, its: {mk(3)}}
fn (scope &D) deep() -> scope [&]It:
    return self.cube[0][0].span()
fn (scope &D) flat() -> scope [&]It:
    return self.its.span()
type V:
    vec [4]int
    ns []int
    o ?[]int
    e It
fn mkv(n int) -> V:
    return V{vec: {n, n, n, n}, ns: {n, n + 1, n + 2, n + 3, n + 4, n + 5, n + 6, n + 7}, o: []int{n, n + 1, n + 2, n + 3, n + 4, n + 5, n + 6, n + 7}, e: mk(n)}
fn nsof(scope v &V) -> scope &[]int:
    return &v.ns
fn main():
    xs := []V{mkv(1), mkv(2)}
    m := Map[str, V]{}
    m['a'] = mkv(1)
    k := 0
    r := ^mkv(1)
    rs := []^V{^mkv(1)}
    for xs[0].ns.span() |v|:
        t := xs
        t[0] = mkv(100)
        t2 := rs
        t2[0] = ^mkv(200)
        junk := []int{7777, 7777, 7777, 7777, 7777, 7777, 7777, 7777}
        print(v)
