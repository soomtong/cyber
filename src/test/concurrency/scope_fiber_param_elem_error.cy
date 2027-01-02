-- As `scope_fiber_list_elem_error`, for the elements of a list behind a parameter (`&o.*[1]`, N-374).
fn kept(p &[]int):
    suspend
    print(p.*[0])
fn work(o &[][]int) -> !void:
    scope |s|:
        s.start(kept, {&o.*[1]})
fn main():
    xs := [][]int{{1, 2}, {3, 4}}
    work(&xs)!

--cytest: error
--CompileError: A fiber of the `scope` block cannot borrow `o.*[1]`: the place is in the elements of a list or behind a reference, and it is not checked while the fibers run. Give the fiber what holds the place (`&xs`) and an index instead.
--
--@MainPath():7:24:
--        s.start(kept, {&o.*[1]})
--                       ^~~~~~~
--
