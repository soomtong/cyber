-- A `scope &self` method through a `?.` chain of an option that holds borrows (`w?.slot()`) borrows the payload in
-- place, an error (N-232 review).
type P2:
    a &int
fn (scope &P2) slot() -> scope &(&int):
    return &self.a
fn main():
    n := 5
    var w ?P2 = P2{a: &n}
    p := w?.slot()
    w = none
    print(p.?.*.*)

--cytest: error
--CompileError: Cannot borrow the payload of a `?.` chain in place: it is in the payload of an option or a choice that holds borrows and no managed value, and an assignment to that option or choice is not checked against a borrow of its payload. Copy it instead.
--
--@MainPath():10:11:
--    p := w?.slot()
--          ^
--
