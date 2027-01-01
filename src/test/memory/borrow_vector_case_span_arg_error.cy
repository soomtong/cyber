-- A vector whose elements hold a case lent as a span argument (`rev(arr)` for `[&]C2`) needs exclusive access to it
-- (N-233).
type C2 enum:
    case s str
    case n int
fn rev(s [&]C2):
    s.reverse()
fn main():
    var arr [2]C2 = {C2.s('abc'), C2.n(4096)}
    switch arr[0]:
        case .s |&x|:
            rev(arr)
            print(x.*)
        else:
            pass

--cytest: error
--CompileError: This needs exclusive access to `arr`, but another borrow of it is alive.
--
--@MainPath():12:17:
--            rev(arr)
--                ^~~
--
