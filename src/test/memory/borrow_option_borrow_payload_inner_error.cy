-- A borrow of a place further inside the payload of an option that holds only borrows (`&w.?.a` of `w ?P2`) is an
-- error as for the payload itself (N-232 review).
type P2:
    a &int
    b &int
fn main():
    n := 5
    var w ?P2 = P2{a: &n, b: &n}
    p := &w.?.a
    w = none
    print(p.*.*)

--cytest: error
--CompileError: Cannot borrow `w.?.a` in place: it is or holds a borrow in the payload of an option or a choice that holds only borrows, and an assignment to that option or choice is not checked against a borrow of its payload. Copy it instead.
--
--@MainPath():9:10:
--    p := &w.?.a
--         ^~~~~~
--
