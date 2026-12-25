-- A `&&self` operator on an element (`xs[0] << v`) changes the owner: it names it (N-46; a text check that took reads apart from changes missed these in the 0.5.11 review).

type P:
    items []str
fn main():
    xs := [][]str{{'a'.repeat(30)}, {'b'.repeat(30)}}
    p := P{items: {'p'.repeat(30)}}
    ys := []str{'y'.repeat(30)}
    var t &str = &ys[0]
    var u &str = &ys[0]
    for 0..2 |i|:
        if i == 1:
            for 0..100 |k|:
                xs[0] << 'q'.repeat(40)
                p.items << 'q'.repeat(40)
        if i == 0:
            t = &xs[0][0]
            u = &p.items[0]
    print(t.*)
    print(u.*)

--cytest: error
--CompileError: `t` gets a borrow of `xs` in this loop that it did not hold when the loop began, and the loop names `xs` elsewhere. The next iteration could change `xs` before the checker sees the borrow. Declare `t` in the loop, or keep an index or a reference (`^T`) instead.
--
--@MainPath():17:17:
--            t = &xs[0][0]
--                ^~~~~~~~~
--
