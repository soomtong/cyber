-- A borrow of the payload of an option that holds a borrow (`p := &w.?` of `w ?&int`) is an error: an assignment `w
-- = none` is not checked against it (N-232).
fn main():
    n := 5
    var w ?&int = &n
    p := &w.?
    w = none
    print(p.*.*)

--cytest: error
--CompileError: Cannot borrow `w.?` in place: it is or holds a borrow in the payload of an option or a choice that holds only borrows, and an assignment to that option or choice is not checked against a borrow of its payload. Copy it instead.
--
--@MainPath():6:10:
--    p := &w.?
--         ^~~~
--
