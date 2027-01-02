-- A fiber of a `scope` block cannot take a borrow that a mark checks for the local that holds it (`r := &ys[1]`): the
-- mark can end before the fibers are done (N-374).
fn kept(p &[]int):
    suspend
    print(p.*[0])
fn work() -> !void:
    xs := [][]int{{1, 2}, {3, 4}}
    ys := xs
    r := &ys[1]
    scope |s|:
        s.start(kept, {r})
    xs[1] = {}
work()!

--cytest: error
--CompileError: A fiber of the `scope` block cannot take the borrow that `r` holds: a mark checks it for `r`, which can end before the fibers are done. Give the fiber what holds the place (`&xs`) and an index instead.
--
--@MainPath():11:23:
--        s.start(kept, {r})
--                      ^~~
--
