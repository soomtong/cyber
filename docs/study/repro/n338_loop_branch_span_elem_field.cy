-- Hole (old and new): a loop by value over a span that a branch gives of a list in an element
-- (`for (if (k == 0) xs[0].ns.span() else xs[1].ns.span()) |v|`) does not mark `xs`. Without the branch new panics
-- (N-334 follow-up, `loop_span_elem_field_panic`). Prints 1 and then 6148914691236517205 seven times.
type It:
    ns []int
fn mk(n int) -> It:
    return It{ns: {n, n + 1, n + 2, n + 3, n + 4, n + 5, n + 6, n + 7}}
fn main():
    xs := []It{mk(1), mk(20)}
    k := 0
    for (if (k == 0) xs[0].ns.span() else xs[1].ns.span()) |v|:
        t := xs
        t[0] = mk(100)
        junk := []int{7777, 7777, 7777, 7777, 7777, 7777, 7777, 7777}
        print(v)
        k += junk[0] - 7777
