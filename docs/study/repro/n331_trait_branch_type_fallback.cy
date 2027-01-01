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
type Fst trait:
    fn fst() -> scope &It
type B:
    with Fst
    rows [][]It
fn (scope &B) fst() -> scope &It:
    return &self.rows[0][0]
fn get(scope d &Dyn[Fst], k int) -> scope &It:
    return if (k == 0) d.fst() else d.fst()
fn main():
    h := mkh()
    b := ^B{rows: {{mk(2), mk(3)}}}
    v := &get(&b.*, 0).ns[0]
    t := b.rows[0]
    t[0] = mk(100)
    junk := []int{7777, 7777, 7777, 7777, 7777, 7777, 7777, 7777}
    print(v.*)
