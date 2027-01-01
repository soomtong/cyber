-- A span of a fixed-size array field whose elements hold a case (`w.arr[..]`) keeps exclusive access to the struct
-- (N-233).
type C2 enum:
    case s str
    case n int
type W:
    arr [2]C2
fn main():
    var w W = W{arr: {C2.s('abc'), C2.n(4096)}}
    sp := w.arr[..]
    sp.reverse()
    switch sp[0]:
        case .n |n|:
            print(n)
        else:
            pass
    switch w.arr[0]:
        case .s |&x|:
            sp.reverse()
            print(x.*)
        else:
            pass

--cytest: error
--CompileError: Cannot borrow `w` while an exclusive borrow of it is alive.
--
--@MainPath():17:12:
--    switch w.arr[0]:
--           ^~~~~
--
