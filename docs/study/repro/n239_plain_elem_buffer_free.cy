-- N-239: a borrow of a plain-data element (`&o.*[1][0]` of `[][]int`) marks only the outer buffer. Replacing the inner
-- slice through `&&[]int` frees the inner buffer, and nothing checks it. The borrow then reads freed memory.
-- Expected: a panic before `p.* = {}`. Actual: prints garbage (6148914691236517205 in a Debug build).
fn show(o &[][]int, p &&[]int):
    t := &o.*[1][0]
    p.* = {}
    print(t.*)

xs := [][]int{{1}, {2}}
ys := xs
show(&ys, &&xs[1])
