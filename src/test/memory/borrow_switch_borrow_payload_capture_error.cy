-- A borrow capture of a payload that is a borrow (`case .r |&x|` of `case r &int`) is an error: an assignment to
-- the control is not checked against it (N-232).
type B enum:
    case r &int
    case n int
fn main():
    m := 5
    var b B = B.r(&m)
    switch b:
        case .r |&x|:
            b = B.n(4096)
            print(x.*.*)
        else:
            pass

--cytest: error
--CompileError: Cannot capture the payload of `b` by borrow: the payload is or holds a borrow, and an assignment to `b` is not checked against a borrow of its payload. Capture it by value: `|x|`.
--
--@MainPath():10:18:
--        case .r |&x|:
--                 ^~
--
