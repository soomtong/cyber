-- An exclusive borrow of a plain-data payload of a choice that holds borrows (`&&b.!n`) would write a borrow of
-- another case after `b = B.r(&m)`, an error (N-232 review).
type B enum:
    case r &int
    case n int
fn main():
    m := 5
    var b B = B.n(1)
    p := &&b.!n
    b = B.r(&m)
    p.* = 4096
    print(b.!r.*)

--cytest: error
--CompileError: Cannot borrow `b.!n` in place: it is in the payload of an option or a choice that holds borrows and no managed value, and an assignment to that option or choice is not checked against a borrow of its payload. Copy it instead.
--
--@MainPath():9:10:
--    p := &&b.!n
--         ^~~~~~
--
