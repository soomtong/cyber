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
--CompileError: Cannot borrow the payload of `h.w` in place: the payload is or holds a borrow, and an assignment to `h.w` is not checked against a borrow of its payload. Copy the payload instead (`h.w.?`).
--
--@MainPath():8:10:
--    p := &h.w.?
--         ^~~~~~
--
