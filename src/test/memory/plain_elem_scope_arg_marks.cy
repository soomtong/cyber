use t 'test'

-- A `scope` result passed with an exclusive borrow of a list that it does not point into does not panic (N-370).
fn first(scope o &[][]int) -> scope &int:
    return &o.*[1][0]

fn usr(r &int, p &&[]int) -> int:
    p.* = {4}
    return r.* + p.*[0]

xs := [][]int{{1, 5}, {2, 6}}
other := [][]int{{7}}
var q []int = {9}
t.eq(usr(first(&xs), &&q), 6)
ys := xs
t.eq(usr(first(&ys), &&other[0]), 6)

--cytest: pass
