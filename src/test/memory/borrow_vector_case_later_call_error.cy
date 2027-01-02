-- A borrow into a case element of a vector that a local keeps is refused when a later call of the statement could
-- reorder the vector before the mark, as for a list (N-366 review).
type C2 enum:
    case s str
    case n int

fn rev(s [&]C2) -> int:
    s.reverse()
    return 0

fn main():
    var arr [2]C2 = {C2.s('abc' + 'def'), C2.n(4096)}
    sp := arr[..]
    a, k := &arr[0], rev(sp)
    print(k)
    switch a.*:
        case .s |s|: print(s)
        else: pass

--cytest: error
--CompileError: `arr[0]` borrows into a case element of a vector. A later call or change in this statement could reorder the vector before the borrow is checked. Take the borrow in a statement of its own, or after that call.
--
--@MainPath():14:13:
--    a, k := &arr[0], rev(sp)
--            ^~~~~~~
--
