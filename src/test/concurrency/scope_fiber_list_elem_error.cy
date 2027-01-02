-- A fiber of a `scope` block cannot borrow a place in the elements of a list (`&ys[1]`): a copy of the list (`ys := xs`)
-- shares the elements, and `s.start(free, {&&xs[1]})` or the body could free what the fiber reads. No mark checks it
-- while the fibers run (N-374). It read freed memory.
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

--cytest: error
--CompileError: A fiber of the `scope` block cannot borrow `ys[1]`: the place is in the elements of a list or behind a reference, and it is not checked while the fibers run. Give the fiber what holds the place (`&xs`) and an index instead.
--
--@MainPath():15:24:
--        s.start(kept, {&ys[1]})
--                       ^~~~~~
--
