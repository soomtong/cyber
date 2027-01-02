fn kept(p &[]int):
    d := &p.*[0]
    suspend
    junk := []int{99}
    print(d.*)
fn free(q &&[]int):
    q.* = {}
fn work() -> !void:
    xs := [][]int{{1, 2}, {3, 4}}
    ys := xs
    scope |s|:
        s.start(kept, {&ys[1]})
        s.start(free, {&&xs[1]})
work()!
