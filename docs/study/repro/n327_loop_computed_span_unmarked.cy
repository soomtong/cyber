-- UAF: a loop by value over a span of a list at a computed index (no branch). `for us[0].span() |it|` panics as it should.
-- The same with `for us[0].span()[0..] |it|`.
type It:
    ns []int
fn mk(n int) -> It:
    return It{ns: {n, n + 1, n + 2, n + 3, n + 4, n + 5, n + 6, n + 7}}
fn put(a &&It):
    a.* = mk(100)
fn main():
    ws := [][]It{{mk(1), mk(20)}}
    us := ws
    k := 0
    for us[k + 0].span() |it|:
        ws[0] = {mk(9)}
        junk := []int{7777, 7777, 7777, 7777, 7777, 7777, 7777, 7777}
        print(it.ns[0])
