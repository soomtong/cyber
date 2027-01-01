-- A span of a vector in the payload of an option that holds borrows (`w.?[..]`) borrows the payload in place, an
-- error (N-232 review).
fn main():
    m := 5
    var w ?[2]&int = [2]&int{&m, &m}
    s := w.?[..]
    w = none
    print(s[0].*)

--cytest: error
--CompileError: Cannot borrow `w.?` in place: it is in the payload of an option or a choice that holds borrows and no managed value, and an assignment to that option or choice is not checked against a borrow of its payload. Copy it instead.
--
--@MainPath():6:10:
--    s := w.?[..]
--         ^~~
--
