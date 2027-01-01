-- A span of a fixed-size array whose elements hold a case (`arr[..]` of `[2]C`) is an exclusive borrow, so a case
-- payload of the array cannot be captured by borrow while the span can reorder the elements (N-233).
type C2 enum:
    case s str
    case n int
fn main():
    var arr [2]C2 = {C2.s('abc'), C2.n(4096)}
    sp := arr[..]
    switch arr[0]:
        case .s |&x|:
            sp.reverse()
            print(x.*)
        else:
            pass

--cytest: error
--CompileError: Cannot borrow `arr` while an exclusive borrow of it is alive.
--
--@MainPath():9:12:
--    switch arr[0]:
--           ^~~
--
