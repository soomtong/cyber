-- A borrow of the payload of an option that holds a borrow (`p := &w.?` of `w ?&int`) is an error: an assignment `w
-- = none` is not checked against it (N-232).
fn main():
    n := 5
    var w ?&int = &n
    p := &w.?
    w = none
    print(p.*.*)

--cytest: error
--CompileError: Cannot borrow the payload of `w` in place: the payload is or holds a borrow, and an assignment to `w` is not checked against a borrow of its payload. Copy the payload instead (`w.?`).
--
--@MainPath():6:10:
--    p := &w.?
--         ^~~~
--
