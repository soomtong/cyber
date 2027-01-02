-- As `scope_fiber_list_elem_error`, for a place behind a reference (`&h.xs[0]` of `h ^H`, N-374).
type H:
    xs []int
fn kept(p &int):
    suspend
    print(p.*)
fn work() -> !void:
    h := ^H{xs: {1, 2}}
    scope |s|:
        s.start(kept, {&h.xs[0]})
work()!

--cytest: error
--CompileError: A fiber of the `scope` block cannot take `h.xs[0]`: it borrows into the elements of a list or behind a reference, which is not checked while the fibers run. Give the fiber the list itself (`&xs`) and an index instead.
--
--@MainPath():10:24:
--        s.start(kept, {&h.xs[0]})
--                       ^~~~~~~~
--
