type It:
    ns []int
type Fst trait:
    fn items() -> scope [&]It
type B:
    with Fst
    rows [][]It
fn (scope &B) items() -> scope [&]It:
    return self.rows[0].span()
fn mk(n int) -> It:
    return It{ns: {n, n + 1, n + 2, n + 3, n + 4, n + 5, n + 6, n + 7}}
fn each(ds []^Dyn[Fst], b ^B) -> int:
    n := 0
    for ds[0].items() |it|:
        t := b.rows
        t[0] = {mk(9)}
        junk := []int{7777, 7777, 7777, 7777, 7777, 7777, 7777, 7777}
        n += it.ns[0]
    return n
fn main():
    b := ^B{rows: {{mk(2), mk(3)}}}
    print(each({b}, b))
