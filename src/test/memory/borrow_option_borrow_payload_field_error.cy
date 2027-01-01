-- A borrow of the payload of an option field that holds a borrow (`&h.w.?` of `w ?&int`) is an error as for a local
-- (N-232).
type H:
    w ?&int
fn main():
    n := 5
    var h H = H{w: &n}
    p := &h.w.?
    h.w = none
    print(p.*.*)

--cytest: error
--CompileError: Cannot borrow `h.w.?` in place: it is or holds a borrow in the payload of an option or a choice that holds only borrows, and an assignment to that option or choice is not checked against a borrow of its payload. Copy it instead.
--
--@MainPath():8:10:
--    p := &h.w.?
--         ^~~~~~
--
