-- A method that reorders a vector whose elements hold a case (`arr.reverse()`) needs exclusive access to it, so it
-- is an error while a case payload of the vector is captured by borrow (N-233).
type C2 enum:
    case s str
    case n int
fn main():
    var arr [2]C2 = {C2.s('abc'), C2.n(4096)}
    switch arr[0]:
        case .s |&x|:
            arr.reverse()
            print(x.*)
        else:
            pass

--cytest: error
--CompileError: This needs exclusive access to `arr`, but another borrow of it is alive.
--
--@MainPath():10:13:
--            arr.reverse()
--            ^~~
--
